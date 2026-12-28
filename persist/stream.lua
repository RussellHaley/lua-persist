-- Opt-in durable reaction payloads. Entries and their acknowledgement
-- share the source and reaction transactions, respectively.
local codec=require("persist.codec")
local M={}
local function key(prefix,i) return prefix..codec.key(i) end
function M.append(db,list,item)
    list.count=list.count+1
    db.writer:put(key(list.prefix,list.count),codec.encode(item))
end
function M.changes(t,list)
    local i=0
    return function()
        if i==list.count then return end
        i=i+1
        local raw=assert(t:get(key(list.prefix,i)),"PERSIST.JOURNAL")
        local item=codec.decode(raw)
        assert(item.id~=nil and (item.operation=="insert" or item.operation=="update"
            or item.operation=="delete"),"PERSIST.JOURNAL")
        return item
    end
end
function M.clear(t,list)
    for i=1,list.count do t:del(key(list.prefix,i)) end
end
return M
