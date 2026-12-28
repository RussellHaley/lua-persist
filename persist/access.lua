-- The service owns this connection. Only the allowlisted methods below cross
-- the boundary. Neither provider transactions nor internal query objects escape.
local M={}
local failure=require("persist.failure")
local chain={}
for name in ("where filter select map orderBy orderByDescending thenBy thenByDescending startsWith between requireIndex requireBounded withStats after before take"):gmatch("%S+") do chain[name]=true end
local methods={
    collection="get getWithRevision getMany insert insertMany update updateIf delete deleteIf preflight",
    query="toTable first count any each page explain subscribe stream",
    db="collection transaction dispatch capacity cacheStats space cacheLimit compactStep",
    sub="pause resume statistics close"
}
local maintenance={capacity=true,cacheStats=true,space=true,cacheLimit=true,compactStep=true}
local function cover(db)
    local cap=db:capabilities()
    cap.projection="portable"
    cap.policy={version=1,point=true,batch=true,mutation=true,cursor=true,
        seek=db.seek,projection="checked",covering="checked",subscription=true,
        maintenance=cap.maintenance and "privileged" or false,cache=db.env.cacheLimit~=nil,
        nativeWindow=false,fusedFirst=false,directStage=false,countSlot=false,
        request=true,revalidation=db.guard.valid~=nil,retire=true}
    if db.privateCollections then
        cap.capacity,cap.statistics,cap.maintenance=false,false,false
        cap.seek,cap.reverse,cap.compound=false,false,false
        cap.pageProjection,cap.cursorProjection=false,false
        cap.projection,cap.space="allowlisted",false
        local policy=cap.policy
        policy.mutation,policy.cursor,policy.seek=false,false,false
        policy.covering,policy.subscription,policy.maintenance,policy.cache=false,false,false,false
        policy.projection="allowlisted"
        policy.ordered=false
        for _,config in pairs(db.privateCollections) do
            if config.order then policy.ordered=true end
            if config.writes then policy.mutation=true end
        end
    end
    return cap
end
local function scalar(value)
    local kind=type(value)
    return kind=="string" or kind=="boolean" or math.type(value)=="integer"
end
local function privateID(id)
    assert(type(id)=="string" or math.type(id)=="integer","PERSIST.DENIED")
    return id
end
local function snapshotWrite(input,approved,inserting)
    assert(type(input)=="table" and not getmetatable(input),"PERSIST.DENIED")
    local result={}
    for name,value in pairs(input) do
        if inserting and name=="id" then
            result.id=privateID(value)
        else
            assert(approved[name] and scalar(value),"PERSIST.DENIED")
            result[name]=value
        end
    end
    if inserting then assert(result.id~=nil,"PERSIST.DENIED") end
    return result
end
local function project(row,fields)
    if not row then return nil end
    local visible={}
    for _,name in ipairs(fields) do
        local value=row[name]
        -- A selected field must not disclose a structured subtree.
        assert(value==nil or scalar(value),"PERSIST.DENIED")
        visible[name]=value
    end
    return visible
end
local function privateService(db,check)
    return {collection=function(_,name,opts)
        check()
        assert(type(name)=="string" and opts==nil,"PERSIST.DENIED")
        local config=assert(db.privateCollections[name],"PERSIST.DENIED")
        local c=db:collection(name)
        db:_checkCollectionSchema(c,config.schema)
        db.policy.check(c,"collection")
        local function authorizeProjection(id)
            privateID(id)
            db.policy.check(c,"project","id",{table.unpack(config.fields)},nil,nil,nil,id)
        end
        local methods={
            get=function(_,id)
                check()
                authorizeProjection(id)
                return project(c:get(id),config.fields)
            end,
            getWithRevision=function(_,id)
                check()
                authorizeProjection(id)
                local row,revision=c:getWithRevision(id)
                return project(row,config.fields),revision
            end,
            getMany=function(_,ids,opts)
                check()
                assert(opts==nil,"PERSIST.DENIED")
                local n=require("persist.ranges").array(ids,0,256,"PERSIST.BATCH")
                -- Do not reread the caller's array after invoking a guard.
                local chosen={table.unpack(ids,1,n)}
                for i=1,n do authorizeProjection(chosen[i]) end
                local rows=c:getMany(chosen)
                for _,row in ipairs(rows) do
                    row.value=project(row.value,config.fields)
                end
                return rows
            end,
        }
        if config.order then
            function methods:ordered(field,limit,reverse)
                check()
                assert(type(field)=="string" and config.order[field]
                    and (field=="id" or c.indexes[field]),"PERSIST.DENIED")
                assert(reverse==nil or type(reverse)=="boolean","PERSIST.DENIED")
                assert(math.type(limit)=="integer" and limit>=1 and limit<=128,"PERSIST.BUDGET")
                local query=reverse and c:orderByDescending(field) or c:orderBy(field)
                query=query:requireIndex():requireBounded(limit):take(limit)
                local plan=query:explain()
                assert(plan.seek and plan.index==field and not plan.fallback,"PERSIST.PLAN")
                query.privateOrdered=true
                local rows={}
                query:_visit(function(row)
                    rows[#rows+1]=project(row,config.fields)
                end)
                return rows
            end
        end
        local writes=config.writes
        if writes and writes.insert then
            function methods:insert(row)
                check()
                local copy=snapshotWrite(row,writes.insert,true)
                db.policy.point(c,copy.id)
                c:insert(copy)
                return true
            end
        end
        if writes and writes.update then
            function methods:updateIf(id,patch,revision)
                check()
                privateID(id)
                assert(math.type(revision)=="integer" and revision>0,"PERSIST.CONFLICT")
                local copy=snapshotWrite(patch,writes.update,false)
                db.policy.point(c,id)
                c:updateIf(id,copy,revision)
                return true
            end
        end
        if writes and writes.delete then
            function methods:deleteIf(id,revision)
                check()
                privateID(id)
                assert(math.type(revision)=="integer" and revision>0,"PERSIST.CONFLICT")
                db.policy.point(c,id)
                c:deleteIf(id,revision)
                return true
            end
        end
        return methods
    end}
end
local function service(db,b)
    local policy=db.policy
    local function check()
        assert(db.binding==b and not db.closed,"PERSIST.DENIED")
        policy.live(db,"operation")
    end
    if db.privateCollections then return privateService(db,check) end
    local wrap
    local function invoke(obj,name,...)
        check()
        if maintenance[name] then
            policy.check({db=db},"maintenance",name)
        elseif name=="collection" then
            assert(select("#",...)==1,"PERSIST.DENIED")
            local c=obj:collection(...)
            policy.check(c,"collection")
            return wrap(c,"collection")
        elseif name=="transaction" then
            local fn=...
            return db:transaction(function(scope)
                return fn(setmetatable({},{__index=function(_,k)
                    check()
                    local c=scope[k]
                    policy.check(c,"collection")
                    return wrap(c,"collection")
                end,__metatable=false}))
            end)
        elseif chain[name] then
            return wrap(obj[name](obj,...),"query")
        elseif name=="subscribe" or name=="stream" then
            policy.check(obj.base or obj,"subscribe",nil,nil,obj)
            return wrap(obj[name](obj,...),"sub")
        end
        return obj[name](obj,...)
    end
    local lookup={}
    for kind,list in pairs(methods) do
        local f={}
        for name in list:gmatch("%S+") do f[name]=true end
        lookup[kind]=f
    end
    wrap=function(obj,kind)
        local proxy={}
        return setmetatable(proxy,{__metatable=false,__index=function(_,name)
            if lookup[kind][name] or ((kind=="collection" or kind=="query")
                and (chain[name] or lookup.query[name])) then
                local function call(_,...) return invoke(obj,name,...) end
                proxy[name]=call
                return call
            end
        end})
    end
    return wrap(db,"db")
end
local function retirementStatus(db,ok,checked,code,flags,reconcile)
    reconcile=reconcile==true or db.reconcileRequired==true or db.blocked==true
    if reconcile then ok=false end
    local status={closed=db.closed==true,checked=checked,code=code,flags=flags,reconcile=reconcile}
    if status.closed then
        -- Store a separate result so an owner cannot modify the outcome of a retry.
        db.retirement={ok=ok,checked=checked,code=code,flags=flags,reconcile=reconcile}
    end
    return ok,status
end
local function retireIdle(db)
    if db.closed then
        return retirementStatus(db,true,false,false,0,false)
    end
    local code=false
    local reconcile=db.reconcileRequired==true or db.blocked==true
    if (db.provider=="tree" or db.provider=="mapped") and db.env.syncAndClose then
        local accepted,ok,flags=pcall(db.syncAndClose,db)
        if accepted then
            return retirementStatus(db,ok,true,not ok and "IO" or false,flags,reconcile or not ok)
        end
        code=failure.describe(ok,{phase="retire",certainty="none"}).code or "IO"
        if code~="DENIED" and code~="RECOVERY_REQUIRED" then
            return retirementStatus(db,false,false,code,0,reconcile)
        end
        -- These checked-close rejections leave the native owner intact.
        -- Drop the handle and wipe its memory without claiming a verified sync.
        reconcile=reconcile or code=="RECOVERY_REQUIRED"
    elseif reconcile then
        code="RECOVERY_REQUIRED"
    end
    local accepted,err=pcall(db.close,db)
    if not accepted then
        code=failure.describe(err,{phase="retire",certainty="none"}).code or "IO"
        return retirementStatus(db,false,false,code,0,reconcile)
    end
    return retirementStatus(db,code==false,false,code,0,reconcile)
end
local function retire(db)
    db.retiring=true
    if db.retirementRunning or db.binding or db.capture or db.writer or db.reading or db.dispatching then
        return retirementStatus(db,false,false,"BUSY",0,false)
    end
    local previous=db.retirement
    if previous then
        return retirementStatus(db,previous.ok,previous.checked,previous.code,previous.flags,previous.reconcile)
    end
    db.retirementRunning=true
    local ok,status=retireIdle(db)
    db.retirementRunning=nil
    return ok,status
end
function M.connection(db)
    local owner={}
    function owner:capabilities() return cover(db) end
    function owner:retire() return retire(db) end
    function owner:syncAndClose()
        assert(not db.retirementRunning,"PERSIST.BUSY")
        db.retirementRunning=true
        local accepted,ok,flags=pcall(db.syncAndClose,db)
        db.retirementRunning=nil
        if not accepted then error(ok,0) end
        if db.retiring then
            retirementStatus(db,ok,true,not ok and "IO" or false,flags,not ok)
        end
        return ok,flags
    end
    function owner:close()
        assert(not db.binding and not db.retirementRunning,"PERSIST.BUSY")
        db.retirementRunning=true
        local accepted,err=pcall(db.close,db)
        db.retirementRunning=nil
        if not accepted then error(err,0) end
    end
    function owner:request(token,fn)
        if db.retiring then
            return false,failure.describe("PERSIST.DENIED",{phase="begin",certainty="none"})
        end
        if db.binding or db.closed or db.capture or db.writer or db.reading or db.dispatching then
            return false,failure.describe("PERSIST.BUSY",{phase="begin",certainty="none"})
        end
        local b={token=token}
        local certainty
        db.binding=b
        local ok,value=db:attempt(function()
            assert(token~=nil,"PERSIST.DENIED")
            db.policy.live(db,"begin")
            local result=fn(service(db,b))
            db.capture.phase="delivery"
            db.policy.live(db,"delivery")
            if db.env.checkKey then db.env:checkKey() end
            if db.retiring then db.policy.live(db,"delivery") end
            certainty=db.capture.certainty
            return result
        end)
        db.binding=nil
        b.token=nil
        db:_shutdown()
        if db.retiring then
            if certainty=="unknown" or certainty=="committed" then
                db.reconcileRequired=true
            end
            retire(db)
            if ok then
                return false,failure.describe("PERSIST.DENIED",{phase="delivery",certainty=certainty})
            end
        end
        return ok,value
    end
    return owner
end
return M
