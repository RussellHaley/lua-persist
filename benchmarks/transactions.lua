-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- One disposable SDK transaction workload per process. Verification is outside the timer.
package.path="./?.lua;./?/init.lua"
local provider,path,key,operation,mode,n,chunk=table.unpack(arg,1,7)
n,chunk=assert(tonumber(n)),assert(tonumber(chunk))
local module=provider=="mbedtls" and "pool-mbedtls" or provider=="openssl" and "pool" or nil
package.cpath=(module and "./build/host/"..module.."/?.so;" or "").."./build/host/?.so"
local opts={provider=provider=="lmdb" and "lmdb" or provider=="sqlite" and "sqlite" or "tree",layout="binary"}
if module then opts.dirtyPages=32 opts.compression="lz4" opts.encryption={keyFile=key} end
local persist=require("persist")
local db=persist.open(path,opts)
local c=declare(db,"items",{slot=1,indexes={"group"},fields={{"group","integer"},{"value","integer"},{"body","bytes"}}})
local last=clock_ns()
local function progress(label,done)
    local now=clock_ns()
    if now-last>5000000000 then
        io.stderr:write(("  %s %s %d/%d\n"):format(provider,label,done,n))
        last=now
    end
end
local function fill(i,r)
    r.id=i
    r.group=i%17
    r.value=i*3
    r.body=("record-%08d"):format(i)
end
-- Seed updates using the same bounded transactions for every provider.
local capacity={CAPACITY=true,MAP_LIMIT=true,SPACE_LIMIT=true,DIRTY_LIMIT=true,CHANGE_LIMIT=true,
    ALLOCATION=true,REVISION_LIMIT=true}
local function classify(err)
    return type(err)=="string" and err:match("PERSIST%.([A-Z_]+)") or "UNCLASSIFIED"
end
local seedok,seederr=pcall(function()
    if operation=="update" then
        for base=0,n-1,25 do
            local count=math.min(25,n-base)
            c:insertMany(count,function(i,r) fill(base+i,r) end)
            progress("seed",base+count)
        end
    end
end)
local function perform()
    local options=mode~="atomic" and {job=true,chunkSize=mode=="progressive" and chunk or nil,
        onProgress=function(event) progress(operation,event.completed) end} or nil
    if operation=="insert" then return c:insertMany(n,fill,options) end
    return c:updateMany(c,function(r) return {value=r.value+1} end,options)
end
local before=db.env.metrics and db.env:metrics() or {}
local start=clock_ns()
local ok,result,job
if seedok then ok,result,job=pcall(perform) else ok,result=false,seederr end
local elapsed=clock_ns()-start
local code=ok and "OK" or classify(result)
if not ok and not capacity[code] then error(result,0) end
local metrics=db.env.metrics and db.env:metrics() or {}
local native=metrics.nativePeak or 0
local bytes=(metrics.bytes or 0)-(before.bytes or 0)
print(("IO,%d,%d"):format((metrics.syncs or 0)-(before.syncs or 0),(metrics.reads or 0)-(before.reads or 0)))
-- Scan all rows, checking IDs, values and payloads, including partial progressive failures.
if ok and mode~="atomic" then
    local checkpoint=db:jobStatus(job)
    assert(checkpoint.status=="completed" and checkpoint.completed==n and #db:pending()==0)
end
local count,changed=0,0
c:each(function(r)
    assert(r.id>=1 and r.id<=n and r.group==r.id%17 and r.body==("record-%08d"):format(r.id))
    local v=r.value-r.id*3
    assert(v==0 or (operation=="update" and v==1))
    count=count+1
    if operation=="update" and v==1 then changed=changed+1 end
end)
if ok then
    assert(count==n and (operation~="update" or changed==n))
else
    if seedok then
        if mode=="atomic" then assert((operation=="insert" and count==0) or (operation=="update" and count==n and changed==0)) end
        assert(operation~="update" or count==n)
    end
end
assert(#db.errors==0)
if db.syncAndClose and opts.provider=="tree" then assert(db:syncAndClose()) else db:close() end
usage(metrics.sqliteHeap or 0,0)
print(("RESULT,%s,%s,%d,%d,%d,%d,%d"):format(ok and "ok" or not seedok and "seed_capacity" or "capacity",code,elapsed,count,changed,native,bytes))
