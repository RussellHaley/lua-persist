-- SDK 0.3. Ordered bounds use unsigned bytes, independent of locale.
local codec=require("persist.codec")
local M={}
local tokens=setmetatable({},{__mode="k"})
M.array,M.names=codec.array,codec.names
-- Order preserving, prefix-free format for binary compound components.
-- Keep the final primary ID in its original encoding for direct lookup.
function M.squeeze(key)
    if key=="f" then return "\1" end
    if key=="t" then return "\255" end
    if key:byte(1)~=105 then return key end
    local a,b,c,d=key:byte(2,5)
    if a<128 then return "\16"..key:sub(2) end
    if a==128 and b==0 then
        if c==0 and d<64 then return string.char(17+d) end
        if c<16 then return string.char(81+c,d) end
    end
    return "a"..key:sub(2)
end
function M.indexes(opts,binary)
    local names,result,defs={},{},{}
    M.array(opts.indexes,1,254,"PERSIST.INDEX")
    for _,def in ipairs(opts.fields or {}) do defs[def[1]]=def end
    for _,item in ipairs(opts.indexes) do
        local spec=type(item)=="table"
        local name=spec and item.name or item
        assert(type(name)=="string" and #name>0 and name~="id" and not names[name],"PERSIST.INDEX")
        names[name]=true
        if spec then
            for k in pairs(item) do assert(k=="name" or k=="fields" or k=="compact","PERSIST.INDEX") end
            local fields=M.names(item.fields,2,"PERSIST.INDEX")
            for _,f in ipairs(fields) do
                assert(f~="id" and (not opts.fields or (defs[f] and not defs[f][3])),"PERSIST.INDEX")
            end
            assert(item.compact==nil or (binary and item.compact==true),"PERSIST.INDEX")
            result[#result+1]={name=name,fields=fields,compact=item.compact}
        end
    end
    return result
end
local function less(a,b)
    for i=1,math.min(#a,#b) do
        local x,y=a:byte(i),b:byte(i)
        if x~=y then return x<y end
    end
    return #a<#b
end
local function successor(s)
    for i=#s,1,-1 do
        local b=s:byte(i)
        if b<255 then return s:sub(1,i-1)..string.char(b+1) end
    end
    error("PERSIST.RANGE")
end
function M.bounds(c,field,a,b,opts)
    assert(type(field)=="string" and type(a)==type(b) and
        (type(a)=="string" or math.type(a)=="integer"),"PERSIST.RANGE")
    opts=opts or {}
    assert(type(opts)=="table","PERSIST.RANGE")
    for k,v in pairs(opts) do
        assert((k=="includeLow" or k=="includeHigh") and type(v)=="boolean","PERSIST.RANGE")
    end
    local low,high=c.key(a),c.key(b)
    assert(not less(high,low),"PERSIST.RANGE")
    return {field=field,low=low,high=high,includeLow=opts.includeLow~=false,includeHigh=opts.includeHigh~=false}
end
local function covered(c,index,q)
    local spec=c.cover and c.cover[index]
    if not spec then return false end
    if spec.full then return true end
    for _,f in ipairs(q.filters or {}) do if not spec.names[f.field] then return false end end
    local proj=q.projection
    if type(proj)=="string" then return spec.names[proj] or false end
    if type(proj)~="table" then return false end
    for _,field in ipairs(proj) do if not spec.names[field] then return false end end
    return true
end
-- Match a whole equality prefix with one seek. Unconstrained suffixes
-- are fine, but a residual filter would require scanning duplicate keys.
local function probePlan(c,f,sample)
    if f.right=="id" then return {index="id",prefix=c.prefix,suffix=""} end
    local fixed,n={},1
    for _,item in ipairs(f.conditions or {}) do
        assert(item.field~=f.right and not fixed[item.field],"PERSIST.PLAN")
        fixed[item.field]=item.key
        n=n+1
    end
    if n==1 and c.indexes[f.right] then
        return {index=f.right,prefix=c:_secondary(f.right),suffix=""}
    end
    for _,spec in ipairs(c.compounds or {}) do
        local prefix,part=spec.prefix,""
        for i=1,n do
            local field=spec.fields[i]
            if field==f.right then prefix,part=prefix..part,""
            elseif fixed[field] then
                part=part..(spec.compact and M.squeeze(fixed[field]) or fixed[field])
            else break end
            if i==n then
                return {index=spec.name,prefix=prefix,suffix=part,compact=spec.compact}
            end
        end
    end
    if sample then sample.missingRelated=f end
    error("PERSIST.NO_INDEX")
end

local function prepare(q,p,sample)
    if not q.extendedFilters then return end
    local db=q.db
    local probes
    for _,f in ipairs(q.filters) do
        if f.related then
            probes=probes or {entries=0,bytes=0}
            assert(db.seek and not db.writer,"PERSIST.PLAN")
            local c=assert(db.collections[f.related],"PERSIST.PLAN")
            local probe=probePlan(c,f,sample)
            probe.collection,probe.cache=c,{}
            probes[f]=probe
            p.related=p.related or {}
            p.related[#p.related+1]={index=probe.index,negative=f.negative or false,
                strategy=f.right=="id" and "get" or "seek"}
            if sample then sample.related=p.related end
        end
    end
    return probes
end

local function plan(q,sample)
    local c=q.base or q
    if not c.db.seek then
        assert(not q.range and not q.order and not q.ties and not q.anchor and not c.compounds,
            "PERSIST.PLAN")
        local prefix,index=c:_equalityIndex(q.filters)
        if sample and q.indexed and not index then sample.missing=true end
        assert(index or not q.indexed,"PERSIST.NO_INDEX")
        return {lo=prefix or c.prefix,secondary=index and index~="id",index=index or false,
            equalityPrefix=index and {index} or {},reverse=false,ordering={},range=false,
            residual=#(q.filters or {})-(index and 1 or 0),seek=false,covering=covered(c,index,q),limit=q.limit,
            fusedFirst=false,scan=not index,budget=q.budget,fallback="cursor"}
    end
    local eq,filters,callback={},q.filters or {},false
    for _,f in ipairs(filters) do
        if f.field then eq[f.field]=f.key elseif f.fn then callback=true end
    end
    local range=q.range
    local order=q.order and q.order.field or (range and range.field)
    local rev=q.order and q.order.rev or false
    local sort={}
    if order then sort[1]=order end
    for _,v in ipairs(q.ties or {}) do
        assert(v.rev==rev and order and sort[#sort]~="id","PERSIST.PLAN")
        sort[#sort+1]=v.field
    end
    if range then assert(order==range.field,"PERSIST.PLAN") end
    if order and sort[#sort]~="id" then sort[#sort+1]="id" end
    local name,base,used,secondary=nil,c.prefix,{},false
    local score,dense,compound=-1,false,nil
    local function option(n,prefix,fields,isSecondary,spec)
        local count=0
        if order then
            count=#fields-#sort
            if count<0 then return end
            for i,v in ipairs(sort) do if v~=fields[count+i] then return end end
            for i=1,count do if not eq[fields[i]] then return end end
        else
            while count<#fields and eq[fields[count+1]] do count=count+1 end
            -- Preserve ID order when no explicit ordering is selected.
            if count==0 or count<#fields-1 then return end
        end
        if count<=score then return end
        score,name,base,used,secondary=count,n,prefix,{},isSecondary
        compound=spec
        dense=spec and spec.compact
        for i=1,count do
            local field=fields[i]
            used[i]=field
            local k=eq[field]
            base=base..(dense and field~="id" and M.squeeze(k) or k)
        end
    end
    option("id",c.prefix,{"id"},false)
    -- An implicit trailing ID can give a secondary index a longer
    -- equality prefix without narrowing the exact primary lookup.
    if order or callback or not eq.id then
        for _,f in ipairs(filters) do
            if not order and f.field and c.indexes[f.field] then
                local field=f.field
                option(field,c:_secondary(field),{field,"id"},true)
            end
        end
        if order and c.indexes[order] then
            option(order,c:_secondary(order),{order,"id"},true)
        end
        for _,spec in ipairs(c.compounds or {}) do
            local fields={table.unpack(spec.fields)}
            fields[#fields+1]="id"
            option(spec.name,spec.prefix,fields,true,spec)
        end
    end
    if sample and not name and (order or q.indexed) then sample.missing=true end
    assert(not order or name,"PERSIST.PLAN")
    assert(not q.indexed or name,"PERSIST.NO_INDEX")
    local lo,hi=base,successor(base)
    if range then
        if range.prefix then
            local encoded=c.key(range.prefix)
            lo=base..encoded:sub(1,c.binary and -3 or -2)
            hi=successor(lo)
        else
            local low,high=range.low,range.high
            if dense and range.field~="id" then low,high=M.squeeze(low),M.squeeze(high) end
            lo,hi=base..low,base..high
            if not range.includeLow then lo=successor(lo) end
            if range.includeHigh then hi=successor(hi) end
        end
    end
    assert(#lo<=256 and #hi<=256,"PERSIST.KEY_LIMIT")
    local why
    if not name then why="primary traversal" end
    return {lo=lo,hi=hi,compact=dense or false,compound=compound,secondary=secondary,index=name or false,equalityPrefix=used,
        reverse=rev,ordering=sort,range=range and (range.prefix and "prefix" or "between") or false,
        residual=#filters-#used,seek=true,covering=covered(c,name,q),limit=q.limit,fusedFirst=false,scan=not name,
        budget=q.budget,fallback=why or false}
end
local function nativeWindow(c,q,p)
    local db=c.db
    return (q.order or q.range) and p.compound and p.residual==0 and not q.anchor
        and c.read and db.env.compoundWindow and not db.policy and not db.privateCollections and not db.writer
        and (q.projection==nil or type(q.projection)=="string")
end
function M.explain(q,fusedFirst)
    local ok,x=pcall(function()
        local p=plan(q)
        prepare(q,p)
        return p
    end)
    if not ok then
        return {index=false,reverse=q.order and q.order.rev or false,limit=q.limit,scan=false,
            fusedFirst=false,covering=false,seek=(q.base or q).db.seek,budget=q.budget,
            fallback=tostring(x):match("PERSIST%.[A-Z_]+") or "PERSIST.PLAN",
            ordering={},equalityPrefix={},range=false,residual=#(q.filters or {})}
    end
    x.fusedFirst=fusedFirst or (q.limit~=0 and not not nativeWindow(q.base or q,q,x))
    x.lo,x.hi,x.secondary,x.compound=nil,nil,nil,nil
    return x
end
local function project(row,projection)
    if not projection then return row end
    if type(projection)=="table" then
        local v={}
        for _,field in ipairs(projection) do v[field]=row[field] end
        return v
    end
    local v
    if type(projection)=="function" then v=projection(row) else v=row[projection] end
    assert(v~=nil,"PERSIST.NIL_RESULT")
    return v
end
-- Limit dense bitmap words across the whole count. A word's Lua
-- representation and table overhead depend on the VM and allocator.
local wordBits=math.maxinteger==2147483647 and 32 or 64
local maxWords=4096//(wordBits//8)

local function countBitmaps(tx,filters,probes,stats)
    local remaining=maxWords
    local packedId=require("persist.packed").id
    for _,f in ipairs(filters) do
        local probe=probes[f]
        if probe and f.right=="id" and probe.collection.binary then
            local c=probe.collection
            local prefix=c.prefix
            local first=tx:seek(prefix,false,false)
            local last=tx:seek(successor(prefix),true,true)
            -- Packed integer keys sort ahead of every string key. Both
            -- endpoints must be integers to cover the collection exactly.
            if first and last and first:sub(1,#prefix+1)==prefix.."i"
                    and last:sub(1,#prefix+1)==prefix.."i" then
                local low,high=packedId(first,#prefix+1),packedId(last,#prefix+1)
                local maxSpan=remaining*wordBits-1
                -- Subtract only after checking the span without overflow
                -- on a Lua build with 32-bit integers.
                if remaining>0 and low<=high and
                        (low>math.maxinteger-maxSpan or high<=low+maxSpan) then
                    local n=(high-low)//wordBits+1
                    if n<=remaining then
                        local words={}
                        for i=1,n do words[i]=0 end
                        for key,raw in tx:cursor(prefix,false) do
                            local id=packedId(key,#prefix+1)
                            stats.bitmapRows=stats.bitmapRows+1
                            local included=true
                            if f.conditions then
                                stats.decodedBytes=stats.decodedBytes+#raw
                                local row=c.decode(raw,id).data
                                for _,condition in ipairs(f.conditions) do
                                    if row[condition.field]~=condition.value then included=false break end
                                end
                            end
                            if included then
                                local offset=id-low
                                local index=offset//wordBits+1
                                words[index]=words[index] | (1<<(offset%wordBits))
                            end
                        end
                        probe.bitmap={low=low,high=high,words=words}
                        remaining=remaining-n
                        stats.bitmapBytes=stats.bitmapBytes+n*(wordBits//8)
                    end
                end
            end
        end
    end
end

-- The cache is per reader. Share both limits across all predicates, and
-- keep probing after saturation without growing the retained key set.
local function related(tx,row,f,probes,stats)
    local value=row[f.localField]
    if value==nil then return false end
    local probe=probes[f]
    local bitmap=probe.bitmap
    if bitmap and math.type(value)=="integer" and value>=-2147483647-1 and value<=2147483647 then
        if value<bitmap.low or value>bitmap.high then return false end
        local offset=value-bitmap.low
        return (bitmap.words[offset//wordBits+1] & (1<<(offset%wordBits)))~=0
    end
    local c=probe.collection
    assert(f.right~="id" or type(value)~="boolean","PERSIST.ID")
    local key=c.key(value)
    local hit=probe.cache[key]
    if hit~=nil then
        stats.relatedCacheHits=stats.relatedCacheHits+1
        return hit
    end
    local at=probe.prefix..(probe.compact and M.squeeze(key) or key)..probe.suffix
    assert(#at<=256,"PERSIST.KEY_LIMIT")
    stats.relatedProbes=stats.relatedProbes+1
    if f.right=="id" then
        local raw=tx:get(at)
        hit=raw~=nil
        if hit and f.conditions then
            stats.decodedBytes=stats.decodedBytes+#raw
            local other=c.decode(raw,value).data
            for _,condition in ipairs(f.conditions) do
                if other[condition.field]~=condition.value then hit=false break end
            end
        end
    else
        local first=tx:seek(at,false,false)
        hit=first~=nil and first:sub(1,#at)==at
    end
    if probes.entries<64 and probes.bytes+#key<=2048 then
        probe.cache[key]=hit
        probes.entries,probes.bytes=probes.entries+1,probes.bytes+#key
    end
    return hit
end
local function match(row,filters,tx,probes,stats)
    for _,f in ipairs(filters) do
        if f.fn then
            local accepted=not not f.fn(row)
            if accepted==(f.negative or false) then return false end
        elseif f.related then
            if related(tx,row,f,probes,stats)==(f.negative or false) then return false end
        elseif f.unequal then
            if row[f.unequal]==f.value then return false end
        elseif row[f.field]~=f.value then return false end
    end
    return true
end
local function run(q,sample,fn,page,collect,bitmapCount)
    local c=q.base or q
    local db=c.db
    if sample and not page then
        sample.path=bitmapCount and "bitmapCount" or (db.seek and "seek" or "cursor")
    end
    -- A full primary key needs no successor bound or candidate scoring.
    -- Keep the same key limit as a seek plan. Pages still validate tokens
    -- and writers still pass the ordinary plan admission checks below.
    local direct=not page and q.filters and not q.order and not q.range and c:_primaryFilter(q)
    local p
    if direct then
        local key=c.prefix..direct.key
        assert(not db.seek or #key<=256,"PERSIST.KEY_LIMIT")
        p={lo=key,index="id",equalityPrefix={"id"},reverse=false,seek=db.seek}
    else p=plan(q,sample) end
    if sample then sample.index,sample.equalityCount=p.index,#p.equalityPrefix end
    local probes=prepare(q,p,sample)
    if db.writer then
        -- No continuation tokens or arbitrary callbacks across staged revisions.
        assert(not page and not q.anchor and not q.order and not q.range and not q.ties
            and q.indexed and q.budget and p.index and #p.equalityPrefix>0
            and type(q.projection)~="function","PERSIST.PLAN")
        for _,f in ipairs(q.filters) do assert(f.field and not f.fn,"PERSIST.PLAN") end
        -- Memory providers build ordered directories only at commit.
        if db.provider=="memory" or db.provider=="file" then p.seek=false end
    end
    local stats={visited=0,returned=0,primaryFetches=0,decodedBytes=0,physicalBytes=false}
    if probes then stats.relatedProbes,stats.relatedCacheHits=0,0 end
    if q.stats and db.capture then db.capture.stats=stats end
    local anchor=q.anchor
    assert(not anchor or page,"PERSIST.PAGE")
    local backwards=anchor and anchor.before or false
    local reverse=p.reverse~=backwards
    assert(p.seek or not page,"PERSIST.PLAN")
    if db.policy then
        local op=p.seek and "seek" or (p.index and "equality" or "scan")
        db.policy.query(c,q,p.index,op,reverse)
    end
    local at=reverse and p.hi or p.lo
    local strict=reverse
    local signature
    local bounded=q.maxCandidates
    if page then
        assert(not bounded or not backwards,"PERSIST.PAGE")
        assert(type(q.projection)~="function","PERSIST.PLAN")
        for _,f in ipairs(q.filters or {}) do assert(not f.fn,"PERSIST.PLAN") end
        signature=codec.encode({order=q.order,ties=q.ties,filters=q.filters,range=q.range,
            projection=q.projection,index=p.index,scope=db.scope,bounded=bounded and true})
        if anchor then
            local token=tokens[anchor.token]
            assert(token and token.binding==db.binding and token.c==c and token.signature==signature and token.before==backwards,"PERSIST.TOKEN")
            assert(token.rev==db.revision,"PERSIST.STALE")
            at,strict=token.key,true
        end
    end
    local limit=page and (bounded and page or page+1) or q.limit
    if collect and limit and limit<=128 and nativeWindow(c,q,p) then
        local result=db:_read(function()
            local rows,visited,decoded=db.env:compoundWindow(p.lo,p.hi,reverse,limit,c.read,q.projection,
                q.filters,q.budget,p.compound.prefix,#p.compound.fields)
            stats.visited,stats.returned,stats.primaryFetches,stats.decodedBytes=visited,#rows,visited,decoded
            return rows
        end)
        if sample then
            sample.path="window"
            sample.visited,sample.returned=stats.visited,stats.returned
        end
        if q.stats then return result,stats end
        return result
    end
    -- An exact primary key proves the end of the candidate set even
    -- when a residual predicate rejects that one row. Do not spend a
    -- second visit just to discover the end under a one-row budget.
    local point=p.index=="id" and p.equalityPrefix[1]=="id" and not q.order and not q.range
    -- A declarative toTable has no visitor. _read still fences a
    -- yieldable caller, and each always keeps the callback boundary.
    local visitor=not (direct and collect)
    local rows,keys,more={},{},false
    local filters=q.filters or {}
    if bitmapCount then
        stats.bitmapRows,stats.bitmapBytes=0,0
        bitmapCount=not direct and p.index~="id"
    end
    db:_read(function(tx)
        if bitmapCount then countBitmaps(tx,filters,probes,stats) end
        local cursor=not direct and not p.seek and tx:cursor(p.lo,false)
        if direct and sample then sample.path="point" end
        while not limit or stats.returned<limit do
            assert(not q.budget or stats.visited<q.budget,"PERSIST.BUDGET")
            local k,v
            if direct then
                k,v=p.lo,tx:get(p.lo)
                if not v then break end
            else
                if cursor then k,v=cursor()
                else k,v=tx:seek(at,reverse,strict) end
                -- Protected equality cursors may return opaque addresses.
                if not k or (p.seek and (less(k,p.lo) or not less(k,p.hi))) then break end
            end
            at,strict=k,true
            stats.visited=stats.visited+1
            if p.secondary then
                local projected
                if c.cover and c.cover[p.index] then
                    local ref,pos=string.unpack(">s2",v)
                    if p.covering then projected=v:sub(pos) end
                    v=ref
                end
                if p.compact and v=="" then
                    v=k:sub(-5)
                    assert(v:byte()==105,"PERSIST.STALE_INDEX")
                end
                k=c.binary and c.prefix..v or v
                if db.rowPolicy then db.policy.resource(c,k,q) end
                if projected then v=projected
                else
                    v=assert(tx:get(k),"PERSIST.STALE_INDEX")
                    stats.primaryFetches=stats.primaryFetches+1
                end
            elseif db.rowPolicy then db.policy.resource(c,k,q) end
            stats.decodedBytes=stats.decodedBytes+#v
            local id=c.binary and require("persist.packed").id(k:sub(4))
            local decode=p.covering and c.cover[p.index].decode or c.decode
            local row=decode(v,id).data
            if match(row,filters,tx,probes,stats) then
                if page and stats.returned==page then more=true break end
                stats.returned=stats.returned+1
                local value=project(row,q.projection)
                if page then
                    rows[#rows+1]=value
                    keys[#keys+1]=at
                elseif collect then rows[#rows+1]=value
                elseif fn and fn(value,row.id)==false then break end
            end
            if point then break end
            -- Bounded pages never look ahead. Even a rejected candidate
            -- advances the continuation, including on a zero-result page.
            if bounded and (stats.visited>=bounded or stats.returned==page) then
                more=true
                break
            end
        end
    end,visitor)
    if sample then
        sample.visited,sample.returned=stats.visited,stats.returned
        sample.relatedProbes,sample.relatedCacheHits=stats.relatedProbes,stats.relatedCacheHits
        sample.bitmapRows,sample.bitmapBytes=stats.bitmapRows,stats.bitmapBytes
        sample.boundedPage=page and bounded~=nil
        sample.emptyContinuation=sample.boundedPage and more and stats.returned==0
        sample.extraMatch=more and not bounded and 1 or 0
    end
    if not page then
        local result=collect and rows or stats.returned
        if q.stats then return result,stats end
        return result
    end
    if backwards then
        for i=1,#rows//2 do
            local j=#rows+1-i
            rows[i],rows[j]=rows[j],rows[i]
            keys[i],keys[j]=keys[j],keys[i]
        end
    end
    local function issue(key,before)
        if key then
            local t={}
            tokens[t]={binding=db.binding,key=key,c=c,signature=signature,before=before,rev=db.revision}
            return t
        end
    end
    local result={rows=rows,stats=q.stats and stats or nil}
    if bounded then
        if more then result.next=issue(at,false) end
        return result
    end
    if (backwards and more) or (not backwards and anchor) then result.previous=issue(keys[1],true) end
    if backwards or more then result.next=issue(keys[#keys],false) end
    return result
end
function M.page(q,n)
    assert(math.type(n)=="integer" and n>0 and n<=128 and not q.limit,"PERSIST.PAGE")
    local tuner=(q.base or q).db.tuner
    if tuner then return tuner:_query(q,"page",n,run,nil,n) end
    return run(q,nil,nil,n)
end
function M.visit(q,fn,sample,collect)
    local db=(q.base or q).db
    if not db.writer then return run(q,sample,fn,nil,collect) end
    local ok,n,stats=pcall(run,q,nil,fn,nil,collect)
    if not ok then
        -- A caught admission failure must not commit any preceding writes.
        db.failed=true
        error(n,0)
    end
    return n,stats
end
local function count(q,sample)
    return run(q,sample,nil,nil,nil,true)
end
function M.count(q)
    local db=q.db
    if db.tuner then return db.tuner:_query(q,"bitmapCount",nil,count) end
    return count(q)
end
local function collect(q,sample)
    local rows,stats=M.visit(q,nil,sample,true)
    if stats then return rows,stats end
    return rows
end
function M.toTable(q)
    local tuner=(q.base or q).db.tuner
    if tuner then return tuner:_query(q,"seek",q.limit,collect) end
    return collect(q)
end
return M
