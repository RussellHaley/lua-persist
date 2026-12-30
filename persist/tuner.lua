-- Optional workload advisor for trusted Standard handles.
local M={}
local T={}
T.__index=T
local states=setmetatable({},{__mode="k"})
local empty={}

local function bounded(n,default,max)
    if n==nil then return default end
    assert(math.type(n)=="integer" and n>0 and n<=max,"PERSIST.TUNER")
    return n
end

local function clear(state)
    state.queries,state.writes,state.transactions={},{},{committed=0,empty=0,aborted=0,unknown=0}
    state.shapes,state.collections,state.droppedQueries,state.unattributedRows=0,0,0,0
end

function M.new(options)
    if options==nil then options={} end
    assert(type(options)=="table" and not getmetatable(options),"PERSIST.TUNER")
    for key in pairs(options) do
        assert(key=="maxShapes" or key=="maxCollections" or key=="minExecutions","PERSIST.TUNER")
    end
    local self=setmetatable({},T)
    local state={maxShapes=bounded(options.maxShapes,128,4096),
        maxCollections=bounded(options.maxCollections,32,1024),
        minExecutions=bounded(options.minExecutions,3,65536)}
    clear(state)
    states[self]=state
    return self
end

function M._valid(tuner) return states[tuner]~=nil end

function T:reset() clear(states[self]) end

local function add(a,b)
    return math.min(math.maxinteger-a,b)+a
end

local function nameOK(name)
    return type(name)=="string" and #name>0 and #name<=128
end

local function keyPart(value)
    return string.pack(">s2",value)
end

local function fieldsKey(fields)
    local parts={}
    for i,field in ipairs(fields) do parts[i]=keyPart(field) end
    return keyPart(table.concat(parts))
end

local function compoundName(c,fields)
    -- Bound the name even when the logical field names are long.
    local stem="tune_"..table.concat(fields,"_"):gsub("[^%w_]","_"):sub(1,43)
    local occupied={}
    local key=fieldsKey(fields)
    for _,spec in ipairs(c.compounds or empty) do
        if #spec.fields==#fields and fieldsKey(spec.fields)==key then return end
        occupied[spec.name]=true
    end
    local name,suffix=stem,1
    while c.indexes[name] or occupied[name] do
        suffix=suffix+1
        name=stem.."_"..suffix
    end
    return name
end

-- Enumerate the distinct plans reached by placing each indexed equality
-- first. Reuse the planner so providers and compound defaults stay consistent.
function M.queryAdvice(q)
    local errorCode="PERSIST.TUNER_QUERY"
    assert(type(q)=="table" and getmetatable(q)==require("persist.query"),errorCode)
    local c,db=q.base,q.db
    assert(not (db.policy or db.privateCollections or db.sensitiveGC or db.legacySource
        or db.provider=="custom"),errorCode)
    assert(not (db.closed or db.writer or db.reading or db.dispatching or db.blocked
        or db.indexRebuilding),"PERSIST.BUSY")
    assert(q.filters and #q.filters<=32 and not (q.order or q.range or q.anchor or q.ties)
        and type(q.projection)~="function",errorCode)

    local fields,seen={},{}
    for i,filter in ipairs(q.filters) do
        assert(not filter.fn and nameOK(filter.field) and not seen[filter.field],errorCode)
        fields[i],seen[filter.field]=filter.field,true
    end
    local plan=q:explain()
    local result={current={query=q,plan=plan,filterOrder=fields},alternatives={}}
    if seen.id or q.limit==0 then return result end
    local indexes={[plan.index]=true}
    for position,field in ipairs(fields) do
        if c.indexes[field] and not indexes[field] then
            local reordered={q.filters[position]}
            local order={field}
            for i,filter in ipairs(q.filters) do
                if i~=position then
                    reordered[#reordered+1],order[#order+1]=filter,filter.field
                end
            end
            local alternative=q:_withFilters(reordered)
            local actual=alternative:explain()
            if not indexes[actual.index] then
                indexes[actual.index]=true
                result.alternatives[#result.alternatives+1]={query=alternative,plan=actual,
                    filterOrder=order,status="needs replay"}
            end
        end
    end
    if db.seek and #fields>=2 and #plan.equalityPrefix<#fields then
        local allowed=c.tunerFields
        if c.binary and not allowed then
            local schema=require("persist.catalog").schemaOptions(db,c.tag,c.schema)
            if schema.fields then
                allowed={}
                for _,def in ipairs(schema.fields) do
                    if not def[3] and def[2]~="float" then allowed[def[1]]=true end
                end
            end
        end
        local keys={}
        for i,field in ipairs(fields) do
            if allowed and not allowed[field] then return result end
            keys[i]=field
        end
        table.sort(keys)
        local name=compoundName(c,keys)
        if name then
            result.newIndex={operation="add",collection=c.name,name=name,
                definition={fields=keys},status="needs replay"}
        end
    end
    return result
end

local function candidate(c,shape,sample,seen)
    if shape.predicate or seen.id or shape.limit==0 or shape.path=="countSlot" then return end
    local ordered=#shape.order>0
    local fields={}
    if ordered then
        if not c.db.seek and (#shape.order>1 or shape.range or #shape.equality>0) then return end
        if not sample.missing and #shape.equality<=sample.equalityCount then return end
        for _,field in ipairs(shape.equality) do fields[#fields+1]=field end
        for _,field in ipairs(shape.order) do
            if seen[field] then return end
            if field~="id" then fields[#fields+1]=field end
        end
    elseif not sample.index and #shape.equality==1 then
        fields[1]=shape.equality[1]
    end
    if #fields==0 or #fields>32 then return end
    for _,field in ipairs(fields) do
        if c.tunerFields and not c.tunerFields[field] then return end
    end
    if #fields==1 then
        if ordered and #shape.equality>0 then return end
        local field=fields[1]
        if not c.indexes[field] then return {name=field,definition={field=field}} end
    else
        local name=compoundName(c,fields)
        if name then return {name=name,definition={fields=fields}} end
    end
end

local function describeRelationship(f,plan,blocked)
    if not (nameOK(f.related) and nameOK(f.localField) and nameOK(f.right)) then return end
    local conditions={}
    for i,condition in ipairs(f.conditions or empty) do
        if not nameOK(condition.field) then return end
        conditions[i]=condition.field
    end
    table.sort(conditions)
    local index=plan and plan.index
    if index and not nameOK(index) then return end
    return {collection=f.related,localField=f.localField,relatedField=f.right,
        conditions=conditions,negative=f.negative or false,index=index or false,
        strategy=f.right=="id" and "get" or "seek",missingIndex=blocked}
end

local function describeFilters(q,sample)
    local equality,seen={},{}
    local extended=q.extendedFilters
    local related,unequal,sequence
    if extended then related,unequal,sequence={},{},{} end
    local predicate=false
    local fields=#(q.filters or empty)
    for i,filter in ipairs(q.filters or empty) do
        if filter.related then
            fields=fields+#(filter.conditions or empty)
            if fields>32 then return end
            local n=#related+1
            local shape=describeRelationship(filter,sample.related and sample.related[n],sample.missingRelated==filter)
            if not shape then return end
            related[n]=shape
            sequence[i]="r"..keyPart(shape.collection)..keyPart(shape.localField)..keyPart(shape.relatedField)
                ..fieldsKey(shape.conditions)..keyPart(shape.index or "")
                ..string.char(shape.negative and 1 or 0,shape.missingIndex and 1 or 0)
        elseif filter.unequal then
            if not nameOK(filter.unequal) then return end
            unequal[#unequal+1]=filter.unequal
            sequence[i]="n"..keyPart(filter.unequal)
        elseif filter.fn then
            predicate=true
            if sequence then sequence[i]=filter.negative and "N" or "F" end
        else
            local field=filter.field
            if not nameOK(field) then return end
            if not seen[field] then equality[#equality+1],seen[field]=field,true end
            if sequence then sequence[i]="e"..keyPart(field) end
        end
    end
    table.sort(equality)
    local signature=sequence and string.char(#sequence)..table.concat(sequence) or ""
    return equality,seen,predicate,related,unequal,signature
end

local function relatedCandidate(c,f)
    local target=c.db.collections[f.related]
    local fields={f.right}
    local fixed={}
    for i,condition in ipairs(f.conditions or empty) do fixed[i]=condition.field end
    table.sort(fixed)
    for _,field in ipairs(fixed) do fields[#fields+1]=field end
    for _,field in ipairs(fields) do
        if field=="id" or (target.tunerFields and not target.tunerFields[field]) then return end
    end
    if #fields==1 then
        for _,spec in ipairs(target.compounds or empty) do
            if spec.name==f.right then return end
        end
        return {collection=target.name,name=f.right,definition={field=f.right}}
    end
    local name=compoundName(target,fields)
    if name then return {collection=target.name,name=name,definition={fields=fields}} end
end

local function record(state,q,c,sample)
    local path=sample.path
    local index=sample.index or false
    if not nameOK(c.name) or (index and not nameOK(index)) or #(q.filters or empty)>32
        or #(q.ties or empty)>31 then
        state.droppedQueries=add(state.droppedQueries,1)
        return
    end
    local equality,seen,predicate,related,unequal,filterSignature=describeFilters(q,sample)
    if not equality then
        state.droppedQueries=add(state.droppedQueries,1)
        return
    end
    local order={}
    local orderField=q.order and q.order.field or (q.range and q.range.field)
    if q.order or q.range then
        if not nameOK(orderField) then
            state.droppedQueries=add(state.droppedQueries,1)
            return
        end
        order[1]=orderField
    end
    for _,tie in ipairs(q.ties or empty) do
        if not nameOK(tie.field) then
            state.droppedQueries=add(state.droppedQueries,1)
            return
        end
        order[#order+1]=tie.field
    end
    local reverse=q.order and q.order.rev or false
    local range=q.range and (q.range.prefix and "prefix" or "between") or false
    local signature=keyPart(c.name)..fieldsKey(equality)..fieldsKey(order)..keyPart(range or "")
        ..keyPart(path)..keyPart(index or "")..keyPart(tostring(sample.limit))
        ..string.char(reverse and 1 or 0,predicate and 1 or 0,sample.equalityCount)
        ..keyPart(tostring(q.maxCandidates))..filterSignature
    local item=state.queries[signature]
    if not item then
        if state.shapes==state.maxShapes then
            state.droppedQueries=add(state.droppedQueries,1)
            return
        end
        item={collection=c.name,equality=equality,order=order,reverse=reverse,range=range,
            limit=sample.limit,path=path,index=index,predicate=predicate,equalityCount=sample.equalityCount,
            related=related,unequal=unequal,maxCandidates=q.maxCandidates,
            executions=0,missingIndex=0,measured=0,visited=0,returnedSamples=0,returned=0,discarded=0}
        state.queries[signature]=item
        state.shapes=state.shapes+1
    end
    item.executions=add(item.executions,1)
    if sample.missing or sample.missingRelated then item.missingIndex=add(item.missingIndex,1) end
    if sample.missingRelated then
        item.missingRelatedIndex=add(item.missingRelatedIndex or 0,1)
    end
    if sample.relatedProbes~=nil then
        item.relatedProbes=add(item.relatedProbes or 0,sample.relatedProbes)
        item.relatedCacheHits=add(item.relatedCacheHits or 0,sample.relatedCacheHits)
    end
    if sample.bitmapRows~=nil then
        item.bitmapRows=add(item.bitmapRows or 0,sample.bitmapRows)
        -- Continuing an existing map scans rows without another allocation.
        item.bitmapBytes=add(item.bitmapBytes or 0,sample.bitmapBytes or 0)
    end
    if sample.boundedPage then
        item.boundedPages=add(item.boundedPages or 0,1)
        item.emptyContinuationPages=add(item.emptyContinuationPages or 0,sample.emptyContinuation and 1 or 0)
    end
    if sample.returned then
        item.returnedSamples=add(item.returnedSamples,1)
        item.returned=add(item.returned,sample.returned)
    end
    if sample.visited then
        item.measured=add(item.measured,1)
        item.visited=add(item.visited,sample.visited)
        item.discarded=add(item.discarded,sample.visited-sample.returned-(sample.extraMatch or 0))
    end
    if not item.candidate then
        if sample.missingRelated then item.candidate=relatedCandidate(c,sample.missingRelated)
        else item.candidate=candidate(c,item,sample,seen) end
    end
end

function T:_query(q,path,limit,run,...)
    local c=q.base or q
    if c.db.writer or c.db.indexRebuilding then return run(q,nil,...) end
    local sample={path=path,limit=limit,equalityCount=0}
    local result=table.pack(pcall(run,q,sample,...))
    if result[1] or sample.missing or sample.missingRelated then pcall(record,states[self],q,c,sample) end
    if not result[1] then error(result[2],0) end
    return table.unpack(result,2,result.n)
end

function T:_changes() return {rows={},count=0,unattributed=0} end

function T:_changed(batch,name,rows)
    local previous=batch.rows[name]
    if previous then batch.rows[name]=add(previous,rows)
    elseif nameOK(name) and batch.count<states[self].maxCollections then
        batch.rows[name]=rows
        batch.count=batch.count+1
    else batch.unattributed=add(batch.unattributed,rows) end
end

function T:_transaction(outcome,batch)
    local state=states[self]
    state.transactions[outcome]=add(state.transactions[outcome],1)
    if not batch then return end
    state.unattributedRows=add(state.unattributedRows,batch.unattributed)
    for name,rows in pairs(batch.rows) do
        if state.writes[name] then state.writes[name]=add(state.writes[name],rows)
        elseif state.collections<state.maxCollections then
            state.writes[name]=rows
            state.collections=state.collections+1
        else state.unattributedRows=add(state.unattributedRows,rows) end
    end
end

local function copy(value)
    if type(value)~="table" then return value end
    local out={}
    for k,v in pairs(value) do out[k]=copy(v) end
    return out
end

function T:snapshot()
    local state=states[self]
    local keys,queries={},{}
    for key in pairs(state.queries) do keys[#keys+1]=key end
    table.sort(keys)
    for i,key in ipairs(keys) do
        local item=copy(state.queries[key])
        item.candidate=nil
        if item.measured==0 then item.visited,item.discarded=false,false end
        if item.returnedSamples==0 then item.returned=false end
        queries[i]=item
    end
    return {queries=queries,writes=copy(state.writes),transactions=copy(state.transactions),
        droppedQueries=state.droppedQueries,unattributedRows=state.unattributedRows}
end

local replayError="PERSIST.TUNER_REPLAY"

local function plain(t)
    return type(t)=="table" and not getmetatable(t)
end

local function finite(n)
    return type(n)=="number" and n>-math.huge and n<math.huge
end

local function nonnegative(n)
    return finite(n) and n>=0
end

local function candidateKey(collection,definition)
    return keyPart(collection)..fieldsKey(definition.fields or {definition.field})
end

local function projectedDelta(cohorts,beforeKey,afterKey)
    local total=0.0
    for _,cohort in ipairs(cohorts) do
        assert(plain(cohort),replayError)
        local before,after=cohort[beforeKey],cohort[afterKey]
        local calls,samples=cohort.calls,cohort.samples
        if before==nil or after==nil or calls==nil or samples==nil then return end
        assert(nonnegative(before) and nonnegative(after)
            and math.type(calls)=="integer" and calls>=0
            and math.type(samples)=="integer" and samples>0,replayError)
        total=total+(calls/samples)*(after-before)
    end
    assert(finite(total),replayError)
    return total
end

local function score(candidate,evidence,policy,array)
    local reads,writes=evidence.reads,evidence.writes
    if reads==nil or writes==nil then return end
    if array(reads,0,math.maxinteger,replayError)==0 then return end
    array(writes,0,math.maxinteger,replayError)
    local readDelta=projectedDelta(reads,"beforeNs","afterNs")
    local writeDelta=projectedDelta(writes,"beforeBytes","afterBytes")
    if readDelta==nil or writeDelta==nil then return end

    local saved,extra=-readDelta,math.max(0,writeDelta)
    local net=saved-extra*policy.readNsPerExtraByte
    assert(finite(net),replayError)
    candidate.readNsSaved,candidate.extraWriteBytes,candidate.score=saved,extra,net
    if extra>policy.maxExtraBytes then candidate.status="over write budget"
    elseif net<=0 then candidate.status="insufficient gain"
    else candidate.status="recommend" end
end

local function applyReplay(grouped,options)
    assert(plain(options),replayError)
    for key in pairs(options) do assert(key=="policy" or key=="replay",replayError) end
    local policy,replay=options.policy,options.replay
    if policy~=nil or replay~=nil then
        assert(plain(policy) and nonnegative(policy.maxExtraBytes)
            and nonnegative(policy.readNsPerExtraByte),replayError)
    end
    if replay==nil then return end
    local codec=require("persist.codec")
    codec.array(replay,0,math.maxinteger,replayError)
    local seen={}
    for _,evidence in ipairs(replay) do
        assert(plain(evidence) and nameOK(evidence.collection) and plain(evidence.definition),replayError)
        local definition=evidence.definition
        for field in pairs(definition) do assert(field=="field" or field=="fields",replayError) end
        if definition.fields~=nil then
            assert(definition.field==nil,replayError)
            for _,field in ipairs(codec.names(definition.fields,2,replayError)) do
                assert(nameOK(field),replayError)
            end
        else assert(nameOK(definition.field),replayError) end
        local key=candidateKey(evidence.collection,definition)
        local candidate=grouped[key]
        if candidate then
            assert(not seen[key],replayError)
            seen[key]=true
            score(candidate,evidence,policy,codec.array)
        end
    end
end

function T:recommend(options)
    local state=states[self]
    local grouped,result={},{}
    for _,item in pairs(state.queries) do
        local spec=item.candidate
        if spec and (item.discarded>0 or item.missingIndex>0) then
            local collection=spec.collection or item.collection
            local key=candidateKey(collection,spec.definition)
            local r=grouped[key]
            if not r then
                r={operation="add",collection=collection,name=spec.name,definition=copy(spec.definition),
                    executions=0,missingIndex=0,measured=0,visited=0,discarded=0,
                    committedRows=state.writes[collection] or 0,
                    writeCountsComplete=state.unattributedRows==0,status="needs replay"}
                grouped[key]=r
            end
            r.executions=add(r.executions,item.executions)
            r.missingIndex=add(r.missingIndex,item.missingIndex)
            if item.missingRelatedIndex then
                r.missingRelatedIndex=add(r.missingRelatedIndex or 0,item.missingRelatedIndex)
            end
            r.measured=add(r.measured,item.measured)
            r.visited=add(r.visited,item.visited)
            r.discarded=add(r.discarded,item.discarded)
        end
    end
    if options~=nil then applyReplay(grouped,options) end
    for _,r in pairs(grouped) do
        if r.executions>=state.minExecutions then
            if r.measured==0 then r.visited,r.discarded=false,false end
            result[#result+1]=r
        end
    end
    table.sort(result,function(a,b)
        if a.status=="recommend" or b.status=="recommend" then
            if a.status~=b.status then return a.status=="recommend" end
            if a.score~=b.score then return a.score>b.score end
        end
        if a.missingIndex~=b.missingIndex then return a.missingIndex>b.missingIndex end
        local discardA,discardB=a.discarded or 0,b.discarded or 0
        if discardA~=discardB then return discardA>discardB end
        if a.executions~=b.executions then return a.executions>b.executions end
        if a.collection~=b.collection then return a.collection<b.collection end
        if a.name~=b.name then return a.name<b.name end
        return fieldsKey(a.definition.fields or {a.definition.field})<fieldsKey(b.definition.fields or {b.definition.field})
    end)
    return result
end

return M
