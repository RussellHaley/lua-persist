-- Source bridge for key/value consumers. Always uses the new on-disk format.
local codec=require("persist.codec")
local K={}
K.__index=K
local function inWrite(c,fn)
    if c.db.writer then return fn() end
    return c.db:transaction(fn)
end
function K:add_item(k,v)
    assert(v~=nil,"PERSIST.NIL")
    self.c:insert({id=k,value=v})
    return true
end
function K:upsert_item(k,v)
    assert(v~=nil,"PERSIST.NIL")
    return inWrite(self.c,function()
        if self.c:get(k) then self.c:update(k,{value=v}) else self:add_item(k,v) end
        return k
    end)
end
function K:add_items(items)
    return inWrite(self.c,function()
        for k,v in pairs(items) do self:add_item(k,v) end
        return true
    end)
end
function K:get_value(k)
    local r=self.c:get(k)
    if r then return r.value end
end
K.get_item=K.get_value
function K:get_all()
    local rows={}
    self.c:each(function(r) rows[r.id]=r.value end)
    return rows
end
function K:get_keys()
    return self.c:select("id"):toTable()
end
function K:get_items(keys)
    local result={}
    for _,k in pairs(keys) do result[k]=self:get_value(k) end
    return result
end
function K:item_exists(k) return self.c:get(k)~=nil end
function K:delete_item(k) return self.c:delete(k) end
function K:delete_items(keys)
    return inWrite(self.c,function()
        for _,k in pairs(keys) do self:delete_item(k) end
        return true
    end)
end
function K:count() return self.c:count() end
function K:stats() return {ms_entries=self:count()} end
function K:as_tracker(rows)
    local initial=codec.copy(rows or {})
    local state=codec.copy(initial)
    local function commit()
        assert(not self.c.db.writer,"PERSIST.EDIT_SCOPE")
        local snapshot=codec.copy(state)
        self.c.db:transaction(function()
            for k in pairs(initial) do
                if snapshot[k]==nil then self:delete_item(k) end
            end
            for k,v in pairs(snapshot) do
                if initial[k]==nil or codec.encode(v)~=codec.encode(initial[k]) then
                    self:upsert_item(k,v)
                end
            end
        end)
        initial=snapshot
        return true
    end
    return setmetatable({},{
        __index=function(_,k)
            if k=="commit" then return commit end
            return state[k]
        end,
        __newindex=function(_,k,v)
            assert(k~="commit","PERSIST.RESERVED")
            state[k]=v
        end,
        __pairs=function() return pairs(state) end,
        __len=function() return #state end
    })
end
function K:commit(tracker) return tracker:commit() end

return function(P,DB)
    P.open_or_new=P.open
    function DB:open_or_new_db(name)
        local ok,c=pcall(self.collection,self,name)
        if not ok then
            if type(c)~="string" or not c:match("PERSIST%.UNKNOWN_COLLECTION$") then error(c,0) end
            c=self:create(name)
        end
        return setmetatable({c=c},K)
    end
    DB.open_database=DB.open_or_new_db
    local function list(self)
        return self:_read(function(t)
            local names={}
            for _,name in t:cursor("n",false) do names[#names+1]=name end
            return names
        end)
    end
    function DB:list_dbs()
        local names=list(self)
        return names,#names
    end
end
