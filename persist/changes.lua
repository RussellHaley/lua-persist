-- Spill first images into the current provider transaction. Replacing the
-- primary prefix keeps keys and original values within existing size limits.
-- The scratch namespace is removed before publishing the data.
local M={}
local function key(k) return "%"..k:sub(2) end
function M.put(db,k,raw)
    db.writer:put(key(k),raw or "")
end
function M.get(db,c,k,id)
    local raw=db.writer:get(key(k))
    if raw then return {before=raw~="" and c.decode(raw,id) or nil} end
end
function M.remove(db,k) db.writer:del(key(k)) end
function M.promote(db)
    for k,x in pairs(db.pendingRows) do
        M.put(db,k,x.before and db.collections[x.name].encode(x.before))
    end
    db.pendingRows={}
    db.changeStore=M
end
function M.each(db,emit)
    local t=db.writer
    -- Each collection has a prefix-free tag. Delay deletion by one row
    -- so a provider reseeking the previous key cannot skip its successor.
    for name,c in pairs(db.collections) do
        local prev
        for k,raw in t:cursor("%"..c.tag,false) do
            if prev then t:del(prev) end
            prev=k
            if db.watched[name] then
                local primary="r"..k:sub(2)
                local after=t:get(primary)
                local id
                if c.binary then id=require("persist.packed").id(k:sub(#c.prefix+1))
                else id=c.decode(after or raw).data.id end
                emit(name,id,raw~="",after~=nil)
            else emit(name) end
        end
        if prev then t:del(prev) end
    end
end
return M
