-- Inspect and maintain secondary indexes. Repair builds a separate range
-- before switching the active index route.
local codec=require("persist.codec")
local audit=require("persist.maintenance")
local marker="!index-rebuild"
local M={}
local providers={tree=true,mapped=true,sqlite=true,lmdb=true}

local function owner(db)
    assert(providers[db.provider] and db.seek and not db.policy and not db.legacySource
        and not db.privateCollections and not db.sensitiveGC,"PERSIST.INDEX_REBUILD")
    assert(not (db.closed or db.writer or db.reading or db.dispatching or db.blocked)
        and not next(db.subs) and (db.journal or not next(db.rules))
        and #db.queue==0,"PERSIST.BUSY")
end

local function find(c,name)
    if c.indexes[name] then return c:_originalIndex(name),c:_secondary(name) end
    for _,spec in ipairs(c.compounds or {}) do
        if spec.name==name then return spec.originalPrefix,spec.prefix,spec end
    end
end

local function lookup(c,name)
    local original,active,spec=find(c,name)
    assert(original,"PERSIST.NO_INDEX")
    return original,active,spec
end

function M.list(db,collection)
    assert((providers[db.provider] or db.provider=="memory" or db.provider=="file")
        and not db.policy and not db.legacySource and not db.privateCollections
        and not db.sensitiveGC,"PERSIST.DENIED")
    assert(not (db.closed or db.writer or db.reading or db.blocked),"PERSIST.BUSY")
    if db.env.checkKey then db.env:checkKey() end
    local c=db:collection(collection)
    local cover=c.cover and codec.decode(c.schema).cover
    local result={}
    for name in pairs(c.indexes) do
        result[#result+1]={name=name,fields={name},compact=false,cover=cover and cover[name]}
    end
    for _,spec in ipairs(c.compounds or {}) do
        result[#result+1]={name=spec.name,fields={table.unpack(spec.fields)},compact=spec.compact==true}
    end
    table.sort(result,function(a,b) return a.name<b.name end)
    return result
end

local function twin(original)
    return original:sub(1,1):upper()..original:sub(2)
end

local function inside(k,prefix)
    return k and k:sub(1,#prefix)==prefix
end

local function pendingWork(t)
    assert(not inside(t:seek("!job:pending:",false,false),"!job:pending:")
        and not inside(t:seek("Q",false,false),"Q"),"PERSIST.PENDING")
end

local function current(t)
    local raw=t:get(marker)
    return raw and codec.decode(raw)
end

local function save(t,s)
    t:put(marker,codec.encode(s))
end

local function status(s)
    return {collection=s.collection,index=s.index,phase=s.phase,mode=s.mode,operation=s.operation or "rebuild",
        id=s.id,revision=s.revision,total=s.total,imported=s.imported,
        built=s.built,verified=s.checked,published=s.published==true,
        done=s.phase=="done",cancelled=s.cancelled==true}
end

local function preflightStatus(plan)
    local result=status(plan.state)
    result.phase,result.revision="preflight",plan.revision
    result.scanned,result.estimatedBytes=plan.scanned,plan.estimatedBytes
    return result
end

local function commit(db,fn,state)
    local own=db.capture==nil
    if own then db.capture={phase="begin",certainty="none"} end
    local ok,result=pcall(db._write,db,function()
        local result=fn(db.writer)
        db.internalWrite=true
        return result
    end,nil,true,true)
    if not ok or db.indexRunning then db.indexFailureCertainty=db.capture.certainty end
    if ok and state and db.indexRunning then db.indexCommitted=status(state) end
    if own then db.capture=nil end
    if not ok then error(result,0) end
    return result
end

local function legacyStart(db,collection,index,options)
    owner(db)
    assert(not db.indexRebuilding,"PERSIST.INDEX_MAINTENANCE")
    assert(type(collection)=="string" and type(index)=="string","PERSIST.INDEX_REBUILD")
    if options==nil then options={} end
    assert(type(options)=="table" and not getmetatable(options),"PERSIST.INDEX_REBUILD")
    for key in pairs(options) do assert(key=="mode","PERSIST.INDEX_REBUILD") end
    local mode=options.mode==nil and "direct" or options.mode
    assert(mode=="direct" or mode=="sorted","PERSIST.INDEX_REBUILD")
    local c=db:collection(collection)
    local original,active=lookup(c,index)
    local alternate=twin(original)
    assert(active==original or active==alternate,"PERSIST.SCHEMA")
    local target=active==original and alternate or original
    local s=commit(db,function(t)
        assert(not t:get(marker),"PERSIST.INDEX_MAINTENANCE")
        pendingWork(t)
        local copy=t:get("!maintenance1")
        assert(not copy or codec.decode(copy).phase=="verified","PERSIST.INDEX_MAINTENANCE")
        assert(not inside(t:seek(target,false,false),target),"PERSIST.INDEX_REBUILD")
        local state={version=1,collection=collection,index=index,mode=mode,phase="build",
            old=active,target=target,built=0,checked=0,revision=db.revision+1}
        if not db.indexCatalog then t:put("format",db.format.."+index1") end
        save(t,state)
        return state
    end)
    db.indexCatalog,db.indexRebuilding=true,true
    return status(s)
end

function M.status(db)
    owner(db)
    if db.indexPreflight then
        if db.env.checkKey then db.env:checkKey() end
        return preflightStatus(db.indexPreflight)
    end
    local s=db:_read(current)
    return s and status(s)
end

local defaultRows,defaultBytes=20,32768
local function budgetOf(budget)
    if budget==nil then return defaultRows,defaultBytes end
    assert(type(budget)=="table" and not getmetatable(budget),"PERSIST.BUDGET")
    for key in pairs(budget) do assert(key=="rows" or key=="bytes","PERSIST.BUDGET") end
    local rows=budget.rows==nil and defaultRows or budget.rows
    local bytes=budget.bytes==nil and defaultBytes or budget.bytes
    assert(math.type(rows)=="integer" and rows>=1 and rows<=65536
        and math.type(bytes)=="integer" and bytes>=1 and bytes<=64*1024*1024,"PERSIST.BUDGET")
    return rows,bytes
end

-- An opaque, caller-owned checkpoint. Only the last key is kept from the scan.
local checkToken=">BBI8I8I8I8s2s4"
local checkEpoch
local checkOwnerSerial=0

local function checkOwner(db,checkpoint)
    if not db.indexCheckOwner then
        assert(checkpoint==nil,"PERSIST.INDEX_CHECK_STALE")
        checkEpoch=checkEpoch or ("%08x%08x%08x%08x"):format(math.random(0,0x7fffffff),
            math.random(0,0x7fffffff),math.random(0,0x7fffffff),math.random(0,0x7fffffff))
        checkOwnerSerial=checkOwnerSerial+1
        db.indexCheckOwner=checkEpoch..":"..checkOwnerSerial
    end
    return db.indexCheckOwner
end

local function readCheck(identity,checkpoint)
    if checkpoint==nil then return 1,0,0,0,0,nil end
    local stale="PERSIST.INDEX_CHECK_STALE"
    -- Stock providers limit keys to less than 1 KiB.
    assert(type(checkpoint)=="string" and #checkpoint<=#identity+1024,stale)
    local ok,version,phase,primaries,entries,missing,wrong,cursor,binding,last=
        pcall(string.unpack,checkToken,checkpoint)
    assert(ok and version==1 and (phase==1 or phase==2) and primaries>=0
        and entries>=0 and missing>=0 and wrong>=0 and missing<=primaries
        and wrong<=primaries-missing and (phase==2 or entries==0)
        and binding==identity and last==#checkpoint+1,stale)
    return phase,primaries,entries,missing,wrong,cursor~="" and cursor or nil
end

function M.check(db,request,budget,checkpoint)
    owner(db)
    assert(type(request)=="table" and not getmetatable(request)
        and type(request.collection)=="string" and type(request.name)=="string","PERSIST.INDEX_CHECK")
    for k in pairs(request) do
        assert(k=="collection" or k=="name" or k=="storeId","PERSIST.INDEX_CHECK")
    end
    local storeId=request.storeId
    assert(storeId==nil or (type(storeId)=="string" and #storeId>0 and #storeId<=128),"PERSIST.INDEX_CHECK")
    local maxRows,maxBytes=budgetOf(budget)
    assert(not db.indexRebuilding,"PERSIST.INDEX_MAINTENANCE")
    local c=db:collection(request.collection)
    local original,active,spec=lookup(c,request.name)
    local nextCheckpoint
    local report=db:_read(function(t)
        assert(not t:get(marker) and not t:get("!index-workspace"),"PERSIST.INDEX_MAINTENANCE")
        if db.journal then
            assert(not inside(t:seek("Q",false,false),"Q"),"PERSIST.PENDING")
        end
        local revision,format=t:get("revision"),t:get("format")
        local route=t:get("!"..original)
        local storedRoute=route=="1" and twin(original) or route or original
        local stale="PERSIST.INDEX_CHECK_STALE"
        assert(revision==tostring(db.revision) and t:get("s"..c.tag)==c.schema
            and storedRoute==active,stale)
        local identity=codec.encode({db.provider,format,revision,c.name,c.tag,c.schema,
            request.name,active,storeId or false,not storeId and checkOwner(db,checkpoint) or nil})
        local phase,primaries,entries,missing,wrong,cursor=readCheck(identity,checkpoint)
        assert(not cursor or inside(cursor,phase==1 and c.prefix or active),stale)
        local encode=phase==1 and audit._indexEncoder(c,request.name,spec,active)
        local rows,bytes=0,0
        while phase<=2 and rows<maxRows do
            local prefix=phase==1 and c.prefix or active
            local key,value=t:seek(cursor or prefix,false,cursor~=nil)
            if not inside(key,prefix) then
                phase,cursor=phase+1,nil
            else
                local cost=#key+#value
                local expected,actual
                if phase==1 and cost<=maxBytes-bytes then
                    local id=audit._primaryId(c,key)
                    local row=c.decode(value,id).data
                    assert(row.id==id and c.prefix..c.key(id)==key,"PERSIST.VERIFY")
                    local expectedKey
                    expectedKey,expected=encode(row)
                    actual=t:get(expectedKey)
                    cost=cost+#expectedKey+#expected+(actual and #actual or 0)
                end
                if cost>maxBytes-bytes then
                    assert(rows>0,"PERSIST.OVERSIZED")
                    break
                end
                if phase==1 then
                    primaries=primaries+1
                    if actual==nil then missing=missing+1
                    elseif actual~=expected then wrong=wrong+1 end
                else
                    entries=entries+1
                end
                cursor,rows,bytes=key,rows+1,bytes+cost
            end
        end
        local done=phase==3
        local report={done=done,rows=rows,bytes=bytes,primaryRows=primaries,
            indexEntries=entries,missing=missing,wrongValue=wrong}
        if done then
            -- Each primary contributes one distinct expected key. Any matching
            -- key with a wrong value still counts as present.
            report.unexpected=entries-(primaries-missing)
            assert(report.unexpected>=0,"PERSIST.VERIFY")
            report.ok=missing==0 and wrong==0 and report.unexpected==0
            return report
        end
        nextCheckpoint=string.pack(checkToken,1,phase,primaries,entries,missing,wrong,cursor or "",identity)
        return report
    end)
    return report,nextCheckpoint
end

local function less(a,b)
    a,b=a[1],b[1]
    for i=1,math.min(#a,#b) do
        local x,y=a:byte(i),b:byte(i)
        if x~=y then return x<y end
    end
    return #a<#b
end

local function scanPrimaries(t,c,s,spec,maxRows,maxBytes,output,buffered)
    local count,bytes,finished=0,0,false
    local building=s.phase=="build"
    local sorting=building and s.mode=="sorted"
    local entries=sorting and {} or nil
    local verify=not building and audit._indexEncoder(c,s.index,spec,s.target)
    while count<maxRows do
        local pk,raw=t:seek(s.cursor or c.prefix,false,s.cursor~=nil)
        if not inside(pk,c.prefix) then
            if not building then
                assert(not inside(t:seek(s.scanCursor or s.target,false,s.scanCursor~=nil),
                    s.target),"PERSIST.VERIFY")
            end
            finished=true
            break
        end
        assert(#pk+#raw<=maxBytes,"PERSIST.OVERSIZED")
        local id=audit._primaryId(c,pk)
        local row=c.decode(raw,id).data
        assert(row.id==id and c.prefix..c.key(id)==pk,"PERSIST.VERIFY")
        local key,value,scanKey,scanValue
        if building then
            key,value=c:_buildIndexEntry(s.index,spec,s.target,row,pk)
        else
            key,value=verify(row)
            -- Count a candidate entry beside each independently verified primary.
            -- The two cursors have different orders and share a checkpoint.
            scanKey,scanValue=t:seek(s.scanCursor or s.target,false,s.scanCursor~=nil)
            assert(inside(scanKey,s.target),"PERSIST.VERIFY")
        end
        -- Charge the input and encoded output and a conservative per-pair
        -- allowance for the sorted array. The decoder holds one native row.
        local cost=#pk+#raw+#key+#value+(sorting and 128 or 0)+(buffered and 128 or 0)
        if scanKey then cost=cost+#scanKey+#scanValue end
        assert(cost<=maxBytes,"PERSIST.OVERSIZED")
        if bytes+cost>maxBytes then break end
        if entries then entries[#entries+1]={key,value}
        elseif building then (output or t):put(key,value)
        else
            assert(t:get(key)==value,"PERSIST.VERIFY")
            s.scanCursor=scanKey
        end
        s.cursor=pk
        count,bytes=count+1,bytes+cost
    end
    if entries then
        table.sort(entries,less)
        for _,e in ipairs(entries) do (output or t):put(e[1],e[2]) end
    end
    if building then s.built=s.built+count else s.checked=s.checked+count end
    return finished,count,bytes
end

local function deleteIndex(t,s,prefix,maxRows,maxBytes)
    local count,bytes=0,0
    while count<maxRows do
        local k,v=t:seek(s.cursor or prefix,false,s.cursor~=nil)
        if not inside(k,prefix) then return true,count,bytes end
        local cost=#k+#v
        assert(cost<=maxBytes,"PERSIST.OVERSIZED")
        if bytes+cost>maxBytes then break end
        t:del(k)
        s.cursor=k
        count,bytes=count+1,bytes+cost
    end
    return false,count,bytes
end

local function validate(db,s)
    assert(s and s.version==1 and s.revision==db.revision
        and (s.phase=="build" or s.phase=="verify" or s.phase=="cleanup" or s.phase=="cancel"),
        "PERSIST.INDEX_REBUILD_STALE")
    local c=db:collection(s.collection)
    local original,active,spec=lookup(c,s.index)
    local alternate=twin(original)
    assert((s.old==original and s.target==alternate or s.old==alternate and s.target==original)
        and active==(s.published and s.target or s.old),"PERSIST.INDEX_REBUILD_STALE")
    return c,original,spec
end

local schemaKey="!index-schema"
local workspaceKey="!index-workspace"
local operations={add=true,change=true,drop=true,rebuild=true}
local reserve=32768

local function routeList(c)
    local routes={}
    for name in pairs(c.indexes) do
        routes[name]={original=c:_originalIndex(name),active=c:_secondary(name)}
    end
    for _,spec in ipairs(c.compounds or {}) do
        routes[spec.name]={original=spec.originalPrefix,active=spec.prefix}
    end
    return routes
end

local function revised(c,request)
    local options=require("persist.catalog").schemaOptions(c.db,c.tag,c.schema)
    local name,operation,definition=request.name,request.operation,request.definition
    local indexes={}
    for _,spec in ipairs(options.indexes) do
        if (type(spec)=="table" and spec.name or spec)~=name then
            indexes[#indexes+1]=spec
        end
    end
    if options.cover then
        options.cover[name]=nil
        if not next(options.cover) then options.cover=nil end
    end
    if definition then
        assert(type(definition)=="table" and not getmetatable(definition),"PERSIST.INDEX")
        for key in pairs(definition) do
            assert(key=="field" or key=="fields" or key=="compact" or key=="cover","PERSIST.INDEX")
        end
        if definition.fields~=nil then
            assert(definition.field==nil and definition.cover==nil,"PERSIST.INDEX")
            indexes[#indexes+1]={name=name,fields=definition.fields,compact=definition.compact}
        else
            assert(definition.field==name and definition.compact==nil,"PERSIST.INDEX")
            indexes[#indexes+1]=name
            if definition.cover~=nil then
                options.cover=options.cover or {}
                options.cover[name]=definition.cover
            end
        end
    else assert(operation=="drop","PERSIST.INDEX") end
    options.indexes=indexes
    return c.db:_configureIndexCollection(c.name,options)
end

local function chooseTarget(t,c,original,routes)
    local used={}
    for _,entry in pairs(routes) do used[entry.active]=true end
    local function free(prefix)
        return not used[prefix] and not inside(t:seek(prefix,false,false),prefix)
    end
    local alternate=twin(original)
    if free(original) then return original end
    if free(alternate) then return alternate end
    if c.binary and #original==4 then
        local lower,upper=original:sub(1,3),alternate:sub(1,3)
        for i=1,254 do
            local tag=string.char(i)
            if free(lower..tag) then return lower..tag end
            if free(upper..tag) then return upper..tag end
        end
    end
    error("PERSIST.INDEX_REBUILD",0)
end

local function estimate(t,plan,maxRows,maxBytes)
    local source,limits=plan.source,plan.itemLimits
    local cursor=plan.cursor
    local nextRow
    if maxRows then
        nextRow=function()
            local k,v=t:seek(cursor or source.prefix,false,cursor~=nil)
            if inside(k,source.prefix) then return k,v end
        end
    else nextRow=t:cursor(source.prefix,false) end
    local rows,bytes,projected=0,0,0
    while not maxRows or rows<maxRows do
        local k,v=nextRow()
        if not k then return rows,bytes,projected,cursor,true end
        local cost=#k+#v
        if maxBytes and cost>maxBytes-bytes then
            assert(rows>0,"PERSIST.OVERSIZED")
            break
        end
        local id=audit._primaryId(source,k)
        local row=source.decode(v,id).data
        assert(row.id==id,"PERSIST.VERIFY")
        local key,value=plan.encode(row)
        assert(#key<=limits.keyBytes,"PERSIST.KEY_LIMIT")
        assert(#value<=limits.valueBytes,"PERSIST.VALUE_LIMIT")
        cost=cost+#key+#value
        if maxBytes and cost>maxBytes-bytes then
            assert(rows>0,"PERSIST.OVERSIZED")
            break
        end
        -- Allow for internal separators, underfilled pages, and entry headers.
        cursor,rows,bytes=k,rows+1,bytes+cost
        projected=projected+2.0*(#key+#value+24)
    end
    return rows,bytes,projected,cursor,false
end

local function checkLimit(value)
    assert(value==nil or (math.type(value)=="integer" and value>=0),"PERSIST.INDEX_LIMIT")
end

local function volume(db,baseline,growth)
    local s=db:space()
    local ceiling=s.limitBytes
    if growth~=nil and not s.fixedMedia then
        ceiling=math.min(ceiling,math.floor(((baseline or s.fileBytes)+growth*1.0)/s.unitBytes)*(s.unitBytes*1.0))
    end
    local available=db.env.indexFree and db.env:indexFree()
    if available then
        ceiling=math.min(ceiling,math.floor((s.fileBytes+available*1.0)/s.unitBytes)*(s.unitBytes*1.0))
    end
    return s,ceiling
end

local function requireRoom(s,ceiling,estimateBytes)
    local free=s.reusableBytes*1.0+ceiling-s.fileBytes
    if free<estimateBytes then
        error(("Need %.0f bytes, have %.0f at limit %.0f. PERSIST.INDEX_LIMIT")
            :format(estimateBytes,free,ceiling),0)
    end
end

local function nativeOwner(db)
    owner(db)
    assert(db.env.space and db.env.indexLimit,"PERSIST.INDEX_PROVIDER")
end

local function workspaceOwner(db,workspace)
    nativeOwner(workspace)
    assert(workspace~=db and (not db.indexEncrypted or workspace.indexEncrypted),
        "PERSIST.INDEX_WORKSPACE")
end

local function withWorkspace(db,workspace,fn)
    if type(workspace)=="table" then
        workspaceOwner(db,workspace)
        return fn(workspace)
    end
    assert(type(workspace)=="function" and db.env.indexYield,"PERSIST.INDEX_WORKSPACE")
    db.reading=true
    local ok,result=pcall(db.env.indexYield,db.env,function()
        local store=workspace()
        local worked,value=pcall(function()
            workspaceOwner(db,store)
            return fn(store)
        end)
        local closed,err=pcall(function()
            if store.blocked then store:close()
            else assert(store:syncAndClose(),"PERSIST.CLOSE") end
        end)
        if not worked then error(value,0) end
        if not closed then error(err,0) end
        return value
    end)
    db.reading=false
    if not db.env:indexHandleOpen() then db.blocked=true end
    if not ok then error(result,0) end
    local matches=db:_read(function(t) return t:get("revision")==tostring(db.revision) end)
    assert(matches,"PERSIST.INDEX_REBUILD_STALE")
    return result
end

local function workspaceState(t)
    local ownerId=t:get(workspaceKey)
    if ownerId then return ownerId end
    for k in t:cursor("",false) do
        if k~="format" and k~="revision" then return false end
    end
end

local function settings(options,prior)
    options=options or {}
    assert(type(options)=="table" and not getmetatable(options),"PERSIST.INDEX_REBUILD")
    local setup={}
    for _,key in ipairs({"workspace","onProgress","onError","adaptive"}) do
        setup[key]=options[key]
        if setup[key]==nil and prior then setup[key]=prior[key] end
    end
    for _,key in ipairs({"onProgress","onError"}) do
        assert(setup[key]==nil or type(setup[key])=="function","PERSIST.JOB_CALLBACK")
    end
    assert(setup.workspace==nil or type(setup.workspace)=="table"
        or type(setup.workspace)=="function","PERSIST.INDEX_WORKSPACE")
    assert(setup.adaptive==nil or type(setup.adaptive)=="boolean","PERSIST.INDEX")
    checkLimit(options.maxGrowthBytes)
    checkLimit(options.workspaceMaxGrowthBytes)
    return setup
end

local function notify(db,setup,run,initialEvent,previous)
    assert(not db.indexRunning,"PERSIST.BUSY")
    db.indexRunning=true
    local ok,result=pcall(run)
    local outcome
    if ok and setup.onProgress then
        outcome=result
        local event={}
        for key,value in pairs(result) do event[key]=value end
        event.status=result.done and "completed" or result.paused and "paused" or initialEvent or "running"
        event.completed=result.scanned or result.built
        ok,result=pcall(function()
            db.atomic(setup.onProgress,event)
            return result
        end)
        if not ok and outcome.paused then db.indexFailureCertainty="none" end
    end
    if not ok and setup.onError then
        local saved
        if not db.blocked and not db.closed and db.indexPreflight then
            saved=preflightStatus(db.indexPreflight)
        elseif not db.blocked then
            local readOk,pending=pcall(db._read,db,current)
            if readOk then saved=pending and status(pending) end
        end
        local state=outcome or db.indexCommitted or saved or (previous and status(previous))
        local uncertain=db.blocked or (type(setup.workspace)=="table" and setup.workspace.blocked)
        local certainty=db.indexFailureCertainty
        if not certainty or (uncertain and certainty~="committed") then
            certainty=uncertain and "unknown" or "none"
        end
        pcall(db.atomic,setup.onError,{id=state and state.id,
            completed=state and (state.scanned or state.built) or 0,
            phase=state and state.phase,operation=state and state.operation,
            published=state and state.published,done=state and state.done,
            code=type(result)=="string"
                and result:match("PERSIST%.([A-Z_]+)") or "JOB_CALLBACK",
            resumable=saved~=nil and certainty~="unknown" and not (state and state.done),
            certainty=certainty})
    end
    db.indexRunning,db.indexFailureCertainty,db.indexCommitted=nil,nil,nil
    if not ok then error(result,0) end
    return result
end

local function underLimit(db,space,ceiling,hold,fn)
    if space.fixedMedia then
        if space.reusableBytes<hold then return false,"PERSIST.INDEX_LIMIT" end
        return pcall(fn)
    end
    local activeCap=math.floor((ceiling-hold)/space.unitBytes)*(space.unitBytes*1.0)
    if activeCap<space.fileBytes then return false,"PERSIST.INDEX_LIMIT" end
    local capOk,err=pcall(db.env.indexLimit,db.env,activeCap)
    if not capOk then return false,err end
    local ok,result=pcall(fn)
    if not db.blocked then
        local restored,restoreError=pcall(db.env.indexLimit,db.env,space.limitBytes)
        if not restored then
            db.blocked=true
            return false,ok and restoreError or result
        end
    end
    return ok,result
end

local function workspaceCapacity(db,setup,s)
    if not s.workspace then return end
    assert(setup.workspace,"PERSIST.INDEX_WORKSPACE")
    return withWorkspace(db,setup.workspace,function(store)
        assert(store:_read(workspaceState)==nil,"PERSIST.INDEX_WORKSPACE")
        local ws,cap=volume(store,nil,s.workspaceGrowth)
        return {space=ws,ceiling=cap,limits=store.env:limits()}
    end)
end

local function installJob(db,plan,setup,workspaceInfo)
    local s,c,candidate=plan.state,plan.source,plan.candidate
    local space,ceil=volume(db,nil,s.growth)
    local bytes=plan.estimatedBytes+reserve
    requireRoom(space,ceil,bytes)
    s.total,s.baseline=plan.scanned,space.fileBytes
    if workspaceInfo then
        local limits,itemLimits=workspaceInfo.limits,plan.itemLimits
        assert(limits.keyBytes>=itemLimits.keyBytes
            and limits.valueBytes>=itemLimits.valueBytes,"PERSIST.INDEX_WORKSPACE")
        requireRoom(workspaceInfo.space,workspaceInfo.ceiling,bytes)
        s.workspaceBaseline=workspaceInfo.space.fileBytes
    end
    local ok,err=underLimit(db,space,ceil,reserve//2,function()
        commit(db,function(t)
            assert(not t:get(marker) and t:get("revision")==tostring(plan.revision),
                "PERSIST.INDEX_REBUILD_STALE")
            pendingWork(t)
            s.revision=db.revision+1
            t:put("format",db.format.."+index2")
            if candidate~=c then t:put(schemaKey,candidate.schema) end
            save(t,s)
        end,setup.onError and s)
    end)
    if not ok then error(err,0) end
    db.indexPreflight,db.indexAdaptive=nil,nil
    db.indexCatalog,db.indexRebuilding,db.indexSession=true,true,setup
    return status(s)
end

local function startV2(db,request,setup)
    nativeOwner(db)
    assert(not db.indexRebuilding,"PERSIST.INDEX_MAINTENANCE")
    assert(type(request.collection)=="string" and type(request.name)=="string"
        and request.name~="" and operations[request.operation],"PERSIST.INDEX")
    for key in pairs(request) do
        assert(key=="operation" or key=="collection" or key=="name" or key=="definition"
            or key=="mode" or key=="workspace" or key=="maxGrowthBytes" or key=="workspaceMaxGrowthBytes"
            or key=="onProgress" or key=="onError" or key=="preflight" or key=="adaptive","PERSIST.INDEX")
    end
    local operation,name=request.operation,request.name
    assert((request.definition~=nil)==(operation=="add" or operation=="change"),"PERSIST.INDEX")
    local mode=request.mode==nil and "direct" or request.mode
    assert(mode=="direct" or mode=="sorted","PERSIST.INDEX")
    local c=db:collection(request.collection)
    local _,old=find(c,name)
    if operation=="add" then assert(not old,"PERSIST.INDEX_EXISTS")
    else assert(old,"PERSIST.NO_INDEX") end
    local candidate=operation=="rebuild" and c or revised(c,request)
    local workspace=operation~="drop" and setup.workspace or nil
    assert(workspace or request.workspaceMaxGrowthBytes==nil,"PERSIST.INDEX_WORKSPACE")
    local s={version=2,collection=c.name,index=name,operation=operation,mode=mode,
        id=("%08x%08x%08x%08x"):format(math.random(0,0x7fffffff),math.random(0,0x7fffffff),
            math.random(0,0x7fffffff),math.random(0,0x7fffffff)),
        workspace=workspace~=nil,old=old,built=0,checked=0,
        phase=operation=="drop" and "publish" or "build",
        growth=request.maxGrowthBytes,workspaceGrowth=request.workspaceMaxGrowthBytes}
    local plan={state=s,source=c,candidate=candidate,revision=db.revision,
        itemLimits=db.env:limits(),scanned=0,estimatedBytes=0}
    local workspaceInfo
    if not request.preflight then workspaceInfo=workspaceCapacity(db,setup,s) end
    db:_read(function(t)
        assert(not t:get(marker),"PERSIST.INDEX_MAINTENANCE")
        assert(t:get("revision")==tostring(plan.revision),"PERSIST.INDEX_REBUILD_STALE")
        pendingWork(t)
        local copy=t:get("!maintenance1")
        assert(not copy or codec.decode(copy).phase=="verified","PERSIST.INDEX_MAINTENANCE")
        if operation~="drop" then
            local original,_,spec=lookup(candidate,name)
            s.target=chooseTarget(t,c,original,routeList(c))
            plan.encode=audit._indexEncoder(candidate,name,spec,s.target)
            if not request.preflight then
                local scanned,_,bytes=estimate(t,plan)
                plan.scanned,plan.estimatedBytes=scanned,bytes
            end
        end
        return true
    end)
    if request.preflight then
        db.indexPreflight,db.indexRebuilding,db.indexSession=plan,true,setup
        return preflightStatus(plan)
    end
    return installJob(db,plan,setup,workspaceInfo)
end

local function stepPreflight(db,plan,rows,bytes,setup,options)
    local s=plan.state
    if options.maxGrowthBytes~=nil then s.growth=options.maxGrowthBytes end
    if options.workspaceMaxGrowthBytes~=nil then
        assert(s.workspace,"PERSIST.INDEX_WORKSPACE")
        s.workspaceGrowth=options.workspaceMaxGrowthBytes
    end
    local count,used=0,0
    if plan.encode and not plan.finished then
        local projected,cursor,finished
        db:_read(function(t)
            assert(t:get("revision")==tostring(plan.revision),"PERSIST.INDEX_REBUILD_STALE")
            count,used,projected,cursor,finished=estimate(t,plan,rows,bytes)
        end)
        plan.scanned,plan.estimatedBytes=plan.scanned+count,plan.estimatedBytes+projected
        plan.cursor,plan.finished=cursor,finished
    end
    local result
    if not plan.encode or plan.finished then
        result=installJob(db,plan,setup,workspaceCapacity(db,setup,s))
        result.scanned,result.estimatedBytes=plan.scanned,plan.estimatedBytes
    else result=preflightStatus(plan) end
    result.rows,result.bytes=count,used
    return result
end

local function candidateFor(db,c)
    local raw=db:_read(function(t) return t:get(schemaKey) end)
    if not raw then return c end
    local options=require("persist.catalog").schemaOptions(db,c.tag,raw)
    local candidate=db:_configureIndexCollection(c.name,options)
    assert(candidate.schema==raw,"PERSIST.SCHEMA")
    return candidate
end

local function replaceRoutes(t,c,candidate,s)
    local previous,desired=routeList(c),{}
    for name,entry in pairs(routeList(candidate)) do
        local active
        if name==s.index then active=s.target
        else active=assert(previous[name],"PERSIST.SCHEMA").active end
        if active~=entry.original then
            desired["!"..entry.original]=active==twin(entry.original) and "1" or active
        end
    end
    for _,entry in pairs(previous) do
        local key="!"..entry.original
        if not desired[key] and t:get(key) then t:del(key) end
    end
    for key,value in pairs(desired) do
        if t:get(key)~=value then t:put(key,value) end
    end
    if candidate~=c then t:put("s"..c.tag,candidate.schema) end
end

local function refresh(db,c)
    -- Existing handles on this maintenance connection see the published catalog.
    db.collections[c.name]=nil
    local fresh=db:collection(c.name)
    for key in pairs(c) do c[key]=nil end
    for key,value in pairs(fresh) do c[key]=value end
    db.collections[c.name]=c
end

local function buffers()
    return {put=function(self,k,v) self[#self+1]={k,v} end}
end

local function readEntries(source,s,rows,bytes,entries)
    local count,used=0,0
    while count<rows do
        local k,v=source:seek(s.cursor or s.target,false,s.cursor~=nil)
        if not inside(k,s.target) then return true,count,used end
        local cost=#k+#v+128
        assert(cost<=bytes,"PERSIST.OVERSIZED")
        if used+cost>bytes then break end
        entries:put(k,v)
        s.cursor=k
        count,used=count+1,used+cost
    end
    return false,count,used
end

local function pause(s,reason,location)
    local result=status(s)
    result.paused,result.reason,result.location,result.resumable=true,reason,location,true
    return result
end

local function capacityError(err)
    return type(err)=="string" and (err:find("PERSIST.INDEX_LIMIT",1,true)
        or err:find("PERSIST.SPACE_LIMIT",1,true) or err:find("PERSIST.CAPACITY",1,true))
end

local phases={build=true,import=true,verify=true,publish=true,cleanup=true,cancel=true,workspace_cleanup=true}
local function namespace(c,name,prefix)
    if type(prefix)~="string" or prefix:sub(2,1+#c.tag)~=c.tag then return false end
    local kind=prefix:sub(1,1):lower()
    if c.binary and (kind=="x" or kind=="z") then
        return #prefix==4 and prefix:byte(4)>0 and prefix:byte(4)<255
    end
    return (kind=="x" or kind=="y") and prefix:sub(2+#c.tag)==codec.key(name)
end

local function validateJob(c,s)
    assert(operations[s.operation] and phases[s.phase] and s.old~=s.target
        and (s.old==nil)==(s.operation=="add")
        and (s.target==nil)==(s.operation=="drop")
        and (not s.old or namespace(c,s.index,s.old))
        and (not s.target or namespace(c,s.index,s.target)),"PERSIST.INDEX_REBUILD_STALE")
    local _,active=find(c,s.index)
    local expected=s.old
    if s.published then expected=s.target end
    assert(active==expected,"PERSIST.INDEX_REBUILD_STALE")
    local inactive=s.published and s.old or not s.published and s.target
    if inactive then
        for _,route in pairs(routeList(c)) do
            assert(route.active~=inactive,"PERSIST.INDEX_REBUILD_STALE")
        end
    end
end

local function advance(db,s,rows,bytes,setup,options,adaptive)
    local legacy=s.version==1
    if legacy then validate(db,s) else nativeOwner(db) end
    assert((legacy or s.version==2) and s.revision==db.revision,"PERSIST.INDEX_REBUILD_STALE")
    local c=db:collection(s.collection)
    if not legacy then validateJob(c,s) end
    local candidate=not s.published and candidateFor(db,c) or c
    local _,_,spec=find(candidate,s.index)
    local workspace=setup.workspace
    if options.workspaceMaxGrowthBytes~=nil then s.workspaceGrowth=options.workspaceMaxGrowthBytes end
    if options.maxGrowthBytes~=nil then s.growth=options.maxGrowthBytes end
    local phase,previous=s.phase,s.published
    local hold=(phase=="build" or phase=="import") and reserve//2 or 0
    local space,ceiling
    if not legacy then
        space,ceiling=volume(db,s.baseline,s.growth)
        if (space.fixedMedia and space.reusableBytes<hold)
            or (not space.fixedMedia and space.fileBytes>ceiling-hold) then
            return pause(s,"INDEX_LIMIT","database")
        end
    end
    local count,used=0,0
    local pressure
    local function sample(t)
        if not adaptive or not t.pressure then return end
        local dirty,limit,spilled=t:pressure()
        if limit then
            if spilled or dirty>limit*85//100 then pressure=math.min(pressure or math.maxinteger,2*limit)
            elseif not pressure then pressure=math.maxinteger end
        end
    end
    local function checkpoint(t)
        if s.version==2 then
            local saved=current(t)
            assert(saved and saved.id==s.id and saved.revision==s.revision,
                "PERSIST.INDEX_REBUILD_STALE")
        end
        if s.phase=="done" then
            t:del(marker)
            if t:get(schemaKey) then t:del(schemaKey) end
        else
            s.revision=db.revision+1
            save(t,s)
        end
    end
    local function pauseOrError(ok,err,location,store)
        if ok then return end
        if not store.blocked and capacityError(err) then
            return pause(db:_read(current),"INDEX_LIMIT",location)
        end
        error(err,0)
    end
    local imported
    if s.workspace and (phase=="build" or phase=="import" or phase=="workspace_cleanup") then
        if not workspace or (type(workspace)=="table" and (workspace.closed or workspace.blocked)) then
            return pause(s,"INDEX_WORKSPACE","workspace")
        end
        local entries,finished
        if phase=="build" then
            entries=buffers()
            db:_read(function(source)
                finished,count,used=scanPrimaries(source,candidate,s,spec,rows,bytes,entries,true)
                return true
            end)
        end
        local wrote,workspaceError,uncertain
        local opened,openError=pcall(withWorkspace,db,workspace,function(store)
            local readable,claim=pcall(store._read,store,workspaceState)
            if not readable or (claim~=s.id and (claim~=nil or not
                (phase=="workspace_cleanup" or (phase=="build" and s.built==count)))) then
                workspaceError="PERSIST.INDEX_WORKSPACE"
                return
            end
            if phase=="import" then
                imported=buffers()
                store:_read(function(source)
                    finished,count,used=readEntries(source,s,rows,bytes,imported)
                    return true
                end)
                s.imported=(s.imported or 0)+count
                if finished then
                    assert(s.imported==s.built,"PERSIST.VERIFY")
                    s.phase,s.cursor="verify",nil
                end
                wrote=true
                return
            end
            if phase=="workspace_cleanup" and not claim then
                s.phase,wrote="done",true
                return
            end
            local wsSpace,wsCap=volume(store,s.workspaceBaseline,s.workspaceGrowth)
            wrote,workspaceError=underLimit(store,wsSpace,wsCap,phase=="build" and reserve//2 or 0,function()
                commit(store,function(t)
                    assert(workspaceState(t)==claim,"PERSIST.INDEX_WORKSPACE")
                    if phase=="build" then
                        if not claim then t:put(workspaceKey,s.id) end
                        for _,entry in ipairs(entries) do t:put(entry[1],entry[2]) end
                        if finished then s.phase,s.cursor="import",nil end
                    else
                        finished,count,used=deleteIndex(t,s,s.target,rows,bytes)
                        if finished then
                            t:del(workspaceKey)
                            s.phase="done"
                        end
                    end
                    sample(t)
                end)
            end)
            uncertain=store.blocked
            if wrote then
                store.indexCatalog=true
                store.indexRebuilding=s.phase~="done"
            end
        end)
        if not opened then
            if db.blocked then error(openError,0) end
            -- A workspace write may have committed before an unsuccessful
            -- close. Reopening and replaying the same batch is safe.
            if type(openError)=="string" and (openError:find("PERSIST.CLOSE",1,true)
                or openError:find("PERSIST.TREE_OPEN",1,true)) then
                return pause(db:_read(current),"INDEX_WORKSPACE","workspace")
            end
            error(openError,0)
        end
        if not wrote then
            if uncertain then db.indexFailureCertainty="unknown" error(workspaceError,0) end
            if capacityError(workspaceError) then
                return pause(db:_read(current),"INDEX_LIMIT","workspace")
            end
            if workspaceError=="PERSIST.INDEX_WORKSPACE" then
                return pause(db:_read(current),"INDEX_WORKSPACE","workspace")
            end
            error(workspaceError,0)
        end
    end
    local function mainStep()
        commit(db,function(t)
            local finished
            if phase=="build" and not s.workspace then
                finished,count,used=scanPrimaries(t,candidate,s,spec,rows,bytes)
                if finished then s.phase,s.cursor="verify",nil end
            elseif phase=="import" then
                for _,entry in ipairs(imported) do t:put(entry[1],entry[2]) end
            elseif phase=="verify" or phase=="publish" then
                finished=phase=="publish"
                if not finished then
                    finished,count,used=scanPrimaries(t,candidate,s,spec,rows,bytes)
                    if finished then assert(s.checked==s.built,"PERSIST.VERIFY") end
                end
                if finished then
                    replaceRoutes(t,c,candidate,s)
                    s.published,s.cursor,s.scanCursor=true,nil,nil
                    s.phase=s.old and "cleanup" or s.workspace and "workspace_cleanup" or "done"
                end
            elseif phase=="cleanup" or phase=="cancel" then
                local prefix=phase=="cleanup" and s.old or s.target
                finished=not prefix
                if prefix then finished,count,used=deleteIndex(t,s,prefix,rows,bytes) end
                if finished then
                    s.phase,s.cursor=s.workspace and "workspace_cleanup" or "done",nil
                end
            end
            checkpoint(t)
            sample(t)
        end,setup.onError and s)
    end
    local ok,err
    if legacy then ok,err=pcall(mainStep)
    else ok,err=underLimit(db,space,ceiling,hold,mainStep) end
    local stalled=pauseOrError(ok,err,"database",db)
    if stalled then return stalled end
    if s.published and not previous then refresh(db,c) end
    db.indexRebuilding=s.phase~="done"
    local result=status(s)
    result.rows,result.bytes=count,used
    if result.done then db.indexSession=nil end
    return result,pressure
end

function M.start(db,request,name,options)
    assert(not db.indexRunning,"PERSIST.BUSY")
    if type(request)~="table" then
        if db.env.indexLimit and db:_read(function(t) return t:get("format")==db.format.."+index2" end) then
            return M.start(db,{operation="rebuild",collection=request,name=name,
                mode=options and options.mode})
        end
        return legacyStart(db,request,name,options)
    end
    local setup=settings(request)
    assert(request.preflight==nil or type(request.preflight)=="boolean","PERSIST.INDEX")
    return notify(db,setup,function()
        if request.operation=="rebuild" and not db.env.indexLimit and not setup.workspace
            and request.maxGrowthBytes==nil and request.workspaceMaxGrowthBytes==nil
            and request.definition==nil and not request.preflight and not setup.adaptive then
            db.indexSession=setup
            return legacyStart(db,request.collection,request.name,{mode=request.mode})
        end
        return startV2(db,request,setup)
    end,"started")
end

function M.step(db,budget,options)
    owner(db)
    local rows,bytes=budgetOf(budget)
    local setup=settings(options,db.indexSession)
    options=options or {}
    local plan=db.indexPreflight
    if plan then
        return notify(db,setup,function()
            db.indexSession=setup
            return stepPreflight(db,plan,rows,bytes,setup,options)
        end)
    end
    local state=db:_read(current)
    assert(state,"PERSIST.INDEX_REBUILD_STALE")
    local adaptive=setup.adaptive and state.version==2
    local maxRows=adaptive and (budget and budget.rows or 512)
    local controller=db.indexAdaptive
    if adaptive and (not controller or controller.id~=state.id or controller.phase~=state.phase) then
        controller={id=state.id,phase=state.phase,rows=math.min(rows,defaultRows)}
    end
    if adaptive then rows=math.min(maxRows,controller.rows) end
    return notify(db,setup,function()
        db.indexSession=setup
        while true do
            local s=db:_read(current)
            local ok,result,pressure=pcall(advance,db,s,rows,bytes,setup,options,adaptive)
            if ok then
                if adaptive and not result.paused then
                    result.rowLimit=rows
                    local nextRows=rows
                    -- Spills are expected on a bounded writer. Avoid turning
                    -- dirty pressure into a stream of tiny metadata commits.
                    -- Limit growth under pressure to two rows per dirty slot.
                    if pressure and rows>pressure then nextRows=pressure
                    elseif pressure and result.rows==rows then
                        nextRows=math.min(pressure,maxRows,rows+math.max(1,rows//2))
                    end
                    controller.rows=nextRows
                    db.indexAdaptive=not result.done and controller or nil
                elseif not adaptive then db.indexAdaptive=nil end
                return result
            end
            if rows==1 or db.blocked or (type(setup.workspace)=="table" and setup.workspace.blocked) or db.capture
                or type(result)~="string" or not result:find("PERSIST.DIRTY_LIMIT",1,true) then
                error(result,0)
            end
            rows=rows//2
        end
    end,nil,state)
end

function M.cancel(db,options)
    owner(db)
    local setup=settings(options,db.indexSession)
    local plan=db.indexPreflight
    if plan then
        return notify(db,setup,function()
            local result=preflightStatus(plan)
            result.phase,result.done,result.cancelled="done",true,true
            db.indexPreflight,db.indexRebuilding,db.indexSession=nil,false,nil
            return result
        end)
    end
    local s=db:_read(current)
    assert(s and not s.published,"PERSIST.INDEX_REBUILD")
    return notify(db,setup,function()
        if not s.cancelled then
            local function markCancelled()
                commit(db,function(t)
                    s.phase,s.cursor,s.scanCursor,s.cancelled,s.revision="cancel",nil,nil,true,db.revision+1
                    save(t,s)
                end,setup.onError and s)
            end
            if s.version==1 then markCancelled()
            else
                local space,cap=volume(db,s.baseline,s.growth)
                local ok,err=underLimit(db,space,cap,0,markCancelled)
                if not ok then error(err,0) end
            end
        end
        db.indexSession=setup
        return status(s)
    end,nil,s)
end

return M
