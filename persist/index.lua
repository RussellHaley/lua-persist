-- Off-line, one existing index at a time. Lower- and upper-case twins use
-- the same key widths. Primary rows and the collection schema stay in place.
local codec=require("persist.codec")
local audit=require("persist.maintenance")
local marker="!index-rebuild"
local M={}
local providers={tree=true,mapped=true,sqlite=true,lmdb=true}

local function owner(db)
    assert(providers[db.provider] and db.seek and not db.policy and not db.legacySource
        and not db.privateCollections and not db.sensitiveGC,"PERSIST.INDEX_REBUILD")
    assert(not (db.closed or db.writer or db.reading or db.dispatching or db.blocked)
        and not next(db.subs) and not next(db.rules) and #db.queue==0,"PERSIST.BUSY")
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

local function twin(original)
    return original:sub(1,1):upper()..original:sub(2)
end

local function inside(k,prefix)
    return k and k:sub(1,#prefix)==prefix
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

local function commit(db,fn)
    local own=db.capture==nil
    if own then db.capture={phase="begin",certainty="none"} end
    local ok,result=pcall(db._write,db,function()
        local result=fn(db.writer)
        db.internalWrite=true
        return result
    end,nil,true,true)
    if not ok then db.indexFailureCertainty=db.capture.certainty end
    if own then db.capture=nil end
    if not ok then error(result,0) end
    return result
end

local function legacyStart(db,collection,index,options)
    owner(db)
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
        assert(not inside(t:seek("!job:pending:",false,false),"!job:pending:")
            and not inside(t:seek("Q",false,false),"Q"),"PERSIST.PENDING")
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
    local s=db:_read(current)
    return s and status(s)
end

local function budgetOf(budget)
    if budget==nil then return 20,32768 end
    assert(type(budget)=="table" and not getmetatable(budget),"PERSIST.BUDGET")
    for key in pairs(budget) do assert(key=="rows" or key=="bytes","PERSIST.BUDGET") end
    local rows=budget.rows==nil and 20 or budget.rows
    local bytes=budget.bytes==nil and 32768 or budget.bytes
    assert(math.type(rows)=="integer" and rows>=1 and rows<=65536
        and math.type(bytes)=="integer" and bytes>=1 and bytes<=64*1024*1024,"PERSIST.BUDGET")
    return rows,bytes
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

local function estimate(t,source,candidate,name,prefix,limits)
    local _,_,spec=lookup(candidate,name)
    local encode=audit._indexEncoder(candidate,name,spec,prefix)
    local rows,bytes=0,0
    for k,v in t:cursor(source.prefix,false) do
        local id=audit._primaryId(source,k)
        local row=source.decode(v,id).data
        assert(row.id==id,"PERSIST.VERIFY")
        local key,value=encode(row)
        assert(#key<=limits.keyBytes,"PERSIST.KEY_LIMIT")
        assert(#value<=limits.valueBytes,"PERSIST.VALUE_LIMIT")
        -- Allow for internal separators, underfilled pages, and entry headers.
        rows,bytes=rows+1,bytes+2.0*(#key+#value+24)
    end
    return bytes,rows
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
    for _,key in ipairs({"workspace","onProgress","onError"}) do
        setup[key]=options[key]
        if setup[key]==nil and prior then setup[key]=prior[key] end
    end
    for _,key in ipairs({"onProgress","onError"}) do
        assert(setup[key]==nil or type(setup[key])=="function","PERSIST.JOB_CALLBACK")
    end
    assert(setup.workspace==nil or type(setup.workspace)=="table"
        or type(setup.workspace)=="function","PERSIST.INDEX_WORKSPACE")
    checkLimit(options.maxGrowthBytes)
    checkLimit(options.workspaceMaxGrowthBytes)
    return setup
end

local function notify(db,setup,run,initialEvent)
    assert(not db.indexRunning,"PERSIST.BUSY")
    db.indexRunning=true
    local ok,result=pcall(run)
    if ok and setup.onProgress then
        local event={}
        for key,value in pairs(result) do event[key]=value end
        event.status=result.done and "completed" or result.paused and "paused" or initialEvent or "running"
        event.completed=result.built
        ok,result=pcall(function()
            db.atomic(setup.onProgress,event)
            return result
        end)
        if not ok then db.indexFailureCertainty=event.paused and "none" or "committed" end
    end
    if not ok and setup.onError then
        local state
        if not db.blocked then
            local readOk,pending=pcall(db._read,db,current)
            if readOk then state=pending end
        end
        local uncertain=db.blocked or (type(setup.workspace)=="table" and setup.workspace.blocked)
        local certainty=uncertain and "unknown" or db.indexFailureCertainty or "none"
        pcall(db.atomic,setup.onError,{id=state and state.id,completed=state and state.built or 0,
            phase=state and state.phase,code=type(result)=="string"
                and result:match("PERSIST%.([A-Z_]+)") or "JOB_CALLBACK",
            resumable=state~=nil and certainty~="unknown",certainty=certainty})
    end
    db.indexRunning,db.indexFailureCertainty=nil,nil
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

local function startV2(db,request,setup)
    nativeOwner(db)
    assert(type(request.collection)=="string" and type(request.name)=="string"
        and request.name~="" and operations[request.operation],"PERSIST.INDEX")
    for key in pairs(request) do
        assert(key=="operation" or key=="collection" or key=="name" or key=="definition"
            or key=="mode" or key=="workspace" or key=="maxGrowthBytes" or key=="workspaceMaxGrowthBytes"
            or key=="onProgress" or key=="onError","PERSIST.INDEX")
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
    local workspaceInfo
    if workspace then
        workspaceInfo=withWorkspace(db,workspace,function(store)
            assert(store:_read(workspaceState)==nil,"PERSIST.INDEX_WORKSPACE")
            local ws,cap=volume(store,nil,request.workspaceMaxGrowthBytes)
            return {space=ws,ceiling=cap,limits=store.env:limits()}
        end)
    end
    local s={version=2,collection=c.name,index=name,operation=operation,mode=mode,
        id=("%08x%08x%08x%08x"):format(math.random(0,0x7fffffff),math.random(0,0x7fffffff),
            math.random(0,0x7fffffff),math.random(0,0x7fffffff)),
        workspace=workspace~=nil,old=old,built=0,checked=0,
        phase=operation=="drop" and "publish" or "build",
        growth=request.maxGrowthBytes,workspaceGrowth=request.workspaceMaxGrowthBytes}
    local space,ceil=volume(db,nil,s.growth)
    s.baseline=space.fileBytes
    local itemLimits=db.env:limits()
    db:_read(function(t)
        assert(not db.indexRebuilding and not t:get(marker),"PERSIST.INDEX_MAINTENANCE")
        assert(not inside(t:seek("!job:pending:",false,false),"!job:pending:")
            and not inside(t:seek("Q",false,false),"Q"),"PERSIST.PENDING")
        local copy=t:get("!maintenance1")
        assert(not copy or codec.decode(copy).phase=="verified","PERSIST.INDEX_MAINTENANCE")
        local bytes=0
        if operation~="drop" then
            local original=lookup(candidate,name)
            s.target=chooseTarget(t,c,original,routeList(c))
            bytes,s.total=estimate(t,c,candidate,name,s.target,itemLimits)
        else s.total=0 end
        requireRoom(space,ceil,bytes+reserve)
        if workspaceInfo then
            local limits=workspaceInfo.limits
            assert(limits.keyBytes>=itemLimits.keyBytes
                and limits.valueBytes>=itemLimits.valueBytes,"PERSIST.INDEX_WORKSPACE")
            requireRoom(workspaceInfo.space,workspaceInfo.ceiling,bytes+reserve)
            s.workspaceBaseline=workspaceInfo.space.fileBytes
        end
        return true
    end)
    local ok,err=underLimit(db,space,ceil,reserve//2,function()
        commit(db,function(t)
            assert(not t:get(marker) and t:get("revision")==tostring(db.revision),
                "PERSIST.INDEX_REBUILD_STALE")
            s.revision=db.revision+1
            t:put("format",db.format.."+index2")
            if candidate~=c then t:put(schemaKey,candidate.schema) end
            save(t,s)
        end)
    end)
    if not ok then error(err,0) end
    db.indexCatalog,db.indexRebuilding,db.indexSession=true,true,setup
    return status(s)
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

local function advance(db,s,rows,bytes,setup,options)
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
        end)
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
    return result
end

function M.start(db,request,name,options)
    if type(request)~="table" then
        if db.env.indexLimit and db:_read(function(t) return t:get("format")==db.format.."+index2" end) then
            return M.start(db,{operation="rebuild",collection=request,name=name,
                mode=options and options.mode})
        end
        return legacyStart(db,request,name,options)
    end
    local setup=settings(request)
    return notify(db,setup,function()
        if request.operation=="rebuild" and not db.env.indexLimit and not setup.workspace
            and request.maxGrowthBytes==nil and request.workspaceMaxGrowthBytes==nil
            and request.definition==nil then
            db.indexSession=setup
            return legacyStart(db,request.collection,request.name,{mode=request.mode})
        end
        return startV2(db,request,setup)
    end,"started")
end

function M.step(db,budget,options)
    owner(db)
    local state=db:_read(current)
    assert(state,"PERSIST.INDEX_REBUILD_STALE")
    local rows,bytes=budgetOf(budget)
    local setup=settings(options,db.indexSession)
    return notify(db,setup,function()
        db.indexSession=setup
        while true do
            local s=db:_read(current)
            local ok,result=pcall(advance,db,s,rows,bytes,setup,options or {})
            if ok then return result end
            if rows==1 or db.blocked or (type(setup.workspace)=="table" and setup.workspace.blocked) or db.capture
                or type(result)~="string" or not result:find("PERSIST.DIRTY_LIMIT",1,true) then
                error(result,0)
            end
            rows=rows//2
        end
    end)
end

function M.cancel(db,options)
    owner(db)
    local s=db:_read(current)
    assert(s and not s.published,"PERSIST.INDEX_REBUILD")
    local setup=settings(options,db.indexSession)
    return notify(db,setup,function()
        if not s.cancelled then
            local function markCancelled()
                commit(db,function(t)
                    s.phase,s.cursor,s.scanCursor,s.cancelled,s.revision="cancel",nil,nil,true,db.revision+1
                    save(t,s)
                end)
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
    end)
end

return M
