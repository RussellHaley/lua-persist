-- The service owns this connection. Only the allowlisted methods below cross
-- the boundary. Neither provider transactions nor internal query objects escape.
local M={}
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
        request=true,revalidation=db.guard.valid~=nil}
    return cap
end
local function service(db,b)
    local policy=db.policy
    local function check()
        assert(db.binding==b and not db.closed,"PERSIST.DENIED")
        policy.live(db,"operation")
    end
    local wrap
    local function invoke(obj,name,...)
        check()
        if maintenance[name] then
            policy.check({db=db},"maintenance",name)
        elseif name=="collection" then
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
function M.connection(db)
    local owner={}
    function owner:capabilities() return cover(db) end
    function owner:syncAndClose() return db:syncAndClose() end
    function owner:close()
        assert(not db.binding,"PERSIST.BUSY")
        return db:close()
    end
    function owner:request(token,fn)
        if db.binding or db.closed then
            return false,require("persist.failure").describe("PERSIST.BUSY",{phase="begin",certainty="none"})
        end
        local b={token=token}
        db.binding=b
        local ok,value=db:attempt(function()
            assert(token~=nil,"PERSIST.DENIED")
            db.policy.live(db,"begin")
            local result=fn(service(db,b))
            db.capture.phase="delivery"
            db.policy.live(db,"delivery")
            if db.env.checkKey then db.env:checkKey() end
            return result
        end)
        db.binding=nil
        b.token=nil
        db:_shutdown()
        return ok,value
    end
    return owner
end
return M
