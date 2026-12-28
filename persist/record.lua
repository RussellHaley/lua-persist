local codec=require("persist.codec")
local M={}
local states=setmetatable({},{__mode="k"})
local mt={}
-- Child tables belong to the draft. Compare the whole tree at the boundary
-- so nested writes and reversions work without per-field metatables.
function mt:__index(k) return states[self].data[k] end
function mt:__newindex(k,v)
    assert(k~="id","PERSIST.IMMUTABLE_ID")
    states[self].data[k]=v
end
function mt:__pairs() return pairs(states[self].data) end
function M.wrap(c,row)
    local proxy=setmetatable({},mt)
    states[proxy]={c=c,data=row.data,original=codec.encode(row.data),rev=row.rev}
    return proxy
end
function M.dirty(proxy)
    local s=states[proxy]
    return codec.encode(s.data)~=s.original
end
function M.revert(proxy)
    local s=states[proxy]
    s.data=codec.decode(s.original)
end
function M.save(proxy)
    local s=states[proxy]
    local raw=codec.encode(s.data)
    local db=s.c.db
    if db.writer then
        db.stagedDrafts=db.stagedDrafts or {}
        local prior=db.stagedDrafts[s]
        local rev=s.c:_save(s.data,prior and prior.rev or s.rev)
        db.stagedDrafts[s]={rev=rev,raw=raw}
        return rev
    end
    s.rev=s.c:_save(s.data,s.rev)
    s.original=raw
    return s.rev
end
return M
