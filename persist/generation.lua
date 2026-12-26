-- Offline staged copy. Neither activation nor rollback is owned by the SDK.
local codec=require("persist.codec")
local marker="!generation1"
local function verify(a,b,names,links)
    for _,name in ipairs(names) do
        local src,dst=a.collections[name],b.collections[name]
        local totals,entries={},0
        for i in ipairs(dst.counts or {}) do totals[i]=0 end
        local n=src:each(function(row)
            assert(codec.encode(dst:get(row.id))==codec.encode(row),"PERSIST.VERIFY")
            entries=entries+dst:_verifyEntries(row)
            for i,pred in ipairs(dst.counts or {}) do
                local hit=true
                for k,v in pairs(pred) do if row[k]~=v then hit=false break end end
                if hit then totals[i]=totals[i]+1 end
            end
            assert(links(name,row,b.collections)==true,"PERSIST.VERIFY")
        end)
        assert(dst:count()==n,"PERSIST.VERIFY")
        for i,pred in ipairs(dst.counts or {}) do
            local q=dst
            for k,v in pairs(pred) do q=q:where(k,v) end
            assert(q:count()==totals[i],"PERSIST.VERIFY")
        end
        b:_read(function(t)
            for _,tag in ipairs({"x","y","z"}) do
                local nextKey=t:cursor(tag..dst.tag,false)
                while nextKey() do entries=entries-1 end
            end
        end)
        assert(entries==0,"PERSIST.VERIFY")
    end
end
return function(a,b,names,generation,batch,links)
    assert(type(generation)=="string" and #generation>0 and #generation<=128 and
        type(links)=="function","PERSIST.MIGRATION")
    assert(a~=b and not b.journal and not next(b.rules) and not next(b.subs),"PERSIST.DESTINATION")
    for _,d in ipairs({a,b}) do
        assert(d.provider~="custom" and d.seek and not (d.closed or d.writer or d.reading
            or d.dispatching or d.blocked) and #d.queue==0,"PERSIST.MIGRATION")
    end
    require("persist.ranges").array(names,1,64,"PERSIST.MIGRATION")
    assert(math.type(batch)=="integer" and batch>=1 and batch<=math.min(100,b.maxChanges),"PERSIST.BATCH")
    local seen,meta={},{}
    for i,name in ipairs(names) do
        local x,y=a.collections[name],b.collections[name]
        assert(x and y and not seen[name],"PERSIST.MIGRATION")
        seen[name]=true
        meta[i]=codec.encode({name,x.tag,x.schema,y.tag,y.schema})
    end
    local identity=codec.encode({generation,a.format,a.revision,b.format,#names})
    local state=b:_read(function(t)
        local raw=t:get(marker)
        if not raw then
            assert(b.revision==0,"PERSIST.DESTINATION")
            return {id=identity,rev=0,index=1,total=0}
        end
        local s=codec.decode(raw)
        assert(s.id==identity and s.rev==b.revision,"PERSIST.MIGRATION")
        for i,m in ipairs(meta) do assert(t:get(marker..i)==m,"PERSIST.MIGRATION") end
        return s
    end)
    while names[state.index] do
        local name=names[state.index]
        local src,dst=a.collections[name],b.collections[name]
        local rows={}
        a:_read(function(t)
            for _=1,batch do
                local k,v=t:seek(state.key or src.prefix,false,state.key~=nil)
                if not k or k:sub(1,#src.prefix)~=src.prefix then break end
                local id=src.binary and require("persist.packed").id(k:sub(4))
                rows[#rows+1]=src.decode(v,id).data
                state.key=k
            end
        end)
        if #rows>0 then
            b:transaction(function()
                if state.rev==0 then
                    for i,m in ipairs(meta) do b.writer:put(marker..i,m) end
                end
                for _,row in ipairs(rows) do dst:insert(row) end
                state.rev=state.rev+1
                state.total=state.total+#rows
                b.writer:put(marker,codec.encode(state))
            end)
            return false,state.total,name
        end
        state.index=state.index+1
        state.key=nil
    end
    local rev=a.revision
    verify(a,b,names,links)
    assert(a.revision==rev and b.revision==state.rev,"PERSIST.MIGRATION")
    return true,state.total
end
