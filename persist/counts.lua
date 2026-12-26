-- Exact equality counts. One vector per collection, one write at commit.
local codec=require("persist.codec")
local M={}
function M.configure(opts)
    local defs=opts.counts
    require("persist.ranges").array(defs,1,8,"PERSIST.COUNTS")
    local schema,seen={},{}
    for _,f in ipairs(opts.fields or {}) do schema[f[1]]=f[2] end
    for _,pred in ipairs(defs) do
        assert(type(pred)=="table" and not getmetatable(pred),"PERSIST.COUNTS")
        local n=0
        for field,v in pairs(pred) do
            n=n+1
            assert(type(field)=="string" and #field>0 and field~="id","PERSIST.COUNTS")
            local kind=type(v)=="string" and "bytes" or math.type(v) or type(v)
            assert(not opts.fields or schema[field]==kind,"PERSIST.COUNTS")
            codec.key(v)
        end
        local sig=codec.encode(pred)
        assert(n>0 and n<=8 and not seen[sig],"PERSIST.COUNTS")
        seen[sig]=true
    end
    return codec.copy(defs)
end
function M.bind(c,defs)
    c.counts=defs
    -- Slot zero is reserved. Keep metadata outside every record prefix.
    c.countKey="s\0\0"..c.tag
    c.countSizes={}
    for i,pred in ipairs(defs) do
        local n=0
        for _ in pairs(pred) do n=n+1 end
        c.countSizes[i]=n
    end
    c.countFormat=">"..string.rep("i4",#defs)
end
local function load(c,t)
    local raw=t:get(c.countKey)
    if not raw then
        assert(not t:get("s"..c.tag),"PERSIST.COUNT_STATE")
        return nil
    end
    assert(#raw==4*#c.counts,"PERSIST.COUNT_STATE")
    return raw
end
local function member(row,pred)
    if not row then return 0 end
    for field,v in pairs(pred) do if row[field]~=v then return 0 end end
    return 1
end
function M.stage(c,old,new)
    local db=c.db
    if not db.tallies then db.tallies={} end
    local state=db.tallies[c]
    if not state then
        local raw=load(c,db.writer)
        state={raw=raw}
        for i=1,#c.counts do
            state[i]=raw and string.unpack(">i4",raw,4*i-3) or 0
            assert(state[i]>=0,"PERSIST.COUNT_STATE")
        end
        db.tallies[c]=state
    end
    for i,pred in ipairs(c.counts) do
        local delta=member(new,pred)-member(old,pred)
        local n=state[i]+delta
        assert(n>=0 and n<=2147483647,"PERSIST.COUNT_STATE")
        state[i]=n
    end
end
function M.flush(db)
    for c,state in pairs(db.tallies) do
        local raw=string.pack(c.countFormat,table.unpack(state))
        if raw~=state.raw then db.writer:put(c.countKey,raw) end
    end
end
function M.slot(q)
    if not q.filters or q.order or q.projection or q.limit or q.indexed or q.extra then return end
    for i,pred in ipairs(q.base.counts) do
        if #q.filters==q.base.countSizes[i] then
            local matched=true
            for j,f in ipairs(q.filters) do
                if f.fn or not f.field or pred[f.field]~=f.value then matched=false break end
                for k=1,j-1 do
                    if q.filters[k].field==f.field then return end
                end
            end
            if matched then return i end
        end
    end
end
function M.read(c,i)
    return c.db:_read(function(t)
        local state=c.db.tallies and c.db.tallies[c]
        if state then return state[i] end
        local raw=load(c,t)
        local n=raw and string.unpack(">i4",raw,4*i-3) or 0
        assert(n>=0,"PERSIST.COUNT_STATE")
        return n
    end)
end
return M
