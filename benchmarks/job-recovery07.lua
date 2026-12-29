-- Exit without closing the DB after a durable chunk. Resume in a new process.
local path,key,n,profile,action=table.unpack(arg)
n=assert(tonumber(n))
local p=require("persist")
local start=clock_ns()
local opts={provider="tree",layout="binary",compression="lz4",encryption={keyFile=key},
    cachePages=profile=="pc" and 256 or 32,dirtyPages=profile=="pc" and 64 or 32}
local db=p.open(path,opts)
local function patch(row)
    assert(row.value==row.id,"repeated update after restart")
    return {value=row.value+1}
end
if action=="interrupt" then
    local c=db:create("items",{slot=1,fields={{"grp","integer"},{"value","integer"}},indexes={"grp"}})
    for offset=0,n-1,25 do
        c:insertMany(math.min(n-offset,25),function(i,r)
            r.id=offset+i
            r.grp,r.value=r.id%17,r.id
        end)
    end
    c:updateMany(c,patch,{job=true,onProgress=function(event)
        if event.status=="running" and event.completed>=n//2 and event.completed<n then
            os.exit(73,false)
        end
    end})
    error("no checkpoint interruption")
end
assert(action=="resume")
local c=db:collection("items")
local pending=db:pending()
assert(#pending==1 and pending[1].status=="running")
local job=pending[1]
assert(job.completed>=n//2 and job.completed<n)
local opened=clock_ns()
assert(c:updateMany(c,patch,{job=job.id})==n)
local elapsed=clock_ns()-opened
assert(#db:pending()==0 and db:jobStatus(job.id).status=="completed")
assert(db:syncAndClose())
db=p.open(path,opts)
local count=0
db:collection("items"):each(function(row)
    count=count+1
    assert(row.id==count and row.value==count+1 and row.grp==count%17)
end)
assert(count==n and #db:pending()==0 and db:jobStatus(job.id).completed==n)
assert(db:syncAndClose())
print(("RECOVERY,%d,%d,%d,%d"):format(opened-start,elapsed,job.completed,n))
