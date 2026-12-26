-- Offline logical copy. Caller owns both stores and the eventual cutover.
local codec=require("persist.codec")
return function(source,target,names,batch)
    batch=batch or 20
    assert(math.type(batch)=="integer" and batch>=1 and batch<=100,"PERSIST.BATCH")
    assert(source~=target and target.revision==0 and not target.journal and
        not next(target.subs) and not next(target.rules),"PERSIST.DESTINATION")
    for _,db in ipairs({source,target}) do
        assert(not (db.closed or db.writer or db.reading or db.dispatching or db.blocked)
            and #db.queue==0,"PERSIST.BUSY")
    end
    local seen,counts={},{}
    assert(#names>0,"PERSIST.COLLECTION")
    for _,name in ipairs(names) do
        assert(not seen[name] and source.collections[name] and target.collections[name],
            "PERSIST.COLLECTION")
        seen[name]=true
    end
    for _,name in ipairs(names) do
        local src,dst=source.collections[name],target.collections[name]
        local rows={}
        local function flush()
            if #rows==0 then return end
            target:transaction(function()
                for _,row in ipairs(rows) do dst:insert(row) end
            end)
            for _,row in ipairs(rows) do
                assert(codec.encode(dst:get(row.id))==codec.encode(row),"PERSIST.VERIFY")
            end
            rows={}
        end
        counts[name]=src:each(function(row)
            rows[#rows+1]=row
            if #rows==batch then flush() end
        end)
        flush()
        assert(dst:count()==counts[name],"PERSIST.VERIFY")
    end
    return counts
end
