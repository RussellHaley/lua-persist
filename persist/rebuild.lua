-- For bounded independent verification and alternating handles, use persist.maintenance.
-- One offline collection per isolated destination. Caller exclusively owns
-- both handles and supplies a stable, unique source generation identifier.
local codec=require("persist.codec")
local marker="!rebuild1"
return function(src,dst,generation,batch)
    local a,b=src.db,dst.db
    assert(type(generation)=="string" and #generation>0 and #generation<=128,"PERSIST.MIGRATION")
    assert(not a.policy and not b.policy and a~=b and a.seek and b.seek and not b.journal and not next(b.subs)
        and not next(b.rules) and src.name==dst.name,"PERSIST.DESTINATION")
    for _,d in ipairs({a,b}) do
        assert(not (d.writer or d.reading or d.closed or d.dispatching or d.blocked)
            and #d.queue==0,"PERSIST.BUSY")
    end
    batch=batch or 20
    assert(math.type(batch)=="integer" and batch>0 and batch<=math.min(b.maxChanges,100),"PERSIST.BATCH")
    local id=codec.encode({generation,a.revision,a.format,src.name,src.tag,src.schema,b.format,dst.tag,dst.schema})
    local raw=b:_read(function(t) return t:get(marker) end)
    local state=raw and codec.decode(raw) or {id=id,rev=0,count=0}
    assert(state.id==id and state.rev==b.revision,"PERSIST.MIGRATION")
    local rows={}
    a:_read(function(t)
        for _=1,batch do
            local k,v=t:seek(state.key or src.prefix,false,state.key~=nil)
            if not k or k:sub(1,#src.prefix)~=src.prefix then break end
            local pk=src.binary and require("persist.packed").id(k:sub(4))
            rows[#rows+1]=src.decode(v,pk).data
            state.key=k
        end
    end)
    if #rows>0 then
        state.rev=state.rev+1
        state.count=state.count+#rows
        b:transaction(function()
            for _,r in ipairs(rows) do dst:insert(r) end
            b.writer:put(marker,codec.encode(state))
        end)
        return false,state.count
    end
    -- Recheck every committed batch, including those from earlier sessions.
    local n=src:each(function(r)
        assert(codec.encode(dst:get(r.id))==codec.encode(r),"PERSIST.VERIFY")
    end)
    assert(n==state.count and dst:count()==n,"PERSIST.VERIFY")
    return true,n
end
