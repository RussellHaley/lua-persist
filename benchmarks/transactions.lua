-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- One disposable SDK transaction workload per process. Verification is outside the timer.
package.path="./?.lua;./?/init.lua"
local provider,path,key,operation,mode,n,chunk,profile,volume,measure=table.unpack(arg,1,10)
n,chunk=assert(tonumber(n)),assert(tonumber(chunk))
profile=profile or "ram32"
local extended=measure=="extended"
local seedOnly=operation=="seed"
local copied=os.getenv("LP_BENCH_SEEDED")=="1"
assert(not copied or operation=="update")
local encrypted=provider=="mbedtls" or provider=="openssl"
local module=provider=="mbedtls" and "pool-mbedtls/" or provider=="openssl" and profile=="ram32" and "pool/" or ""
package.cpath="./build/host/"..module.."?.so"
local opts={provider=provider=="lmdb" and "lmdb" or provider=="sqlite" and "sqlite" or "tree",layout="binary"}
if encrypted then
    assert(profile=="ram32" or (profile=="pc" and provider=="openssl"))
    opts.dirtyPages=profile=="pc" and 64 or 32
    if profile=="pc" then opts.cachePages=256 end
    if volume=="large" then opts.largeVolume=true end
    opts.compression="lz4"
    opts.encryption={keyFile=key}
end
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
local chunks,samples,sampleStart=0,0,nil
local minimum=mode=="progressive" and chunk or math.min(40,db.maxChanges)
-- updateMany can publish a final metadata-only chunk when the row count is an exact multiple.
local maxChunks=(n+minimum-1)//minimum+1
local stride=(maxChunks+49999)//50000
local function sampleProgress(event)
    if event.status=="running" or event.status=="completed" then
        if sampleStart then
            samples=samples+1
            record_time(samples,clock_ns()-sampleStart)
        end
        chunks=chunks+1
    end
    progress(operation,event.completed)
    if event.status~="completed" and chunks%stride==0 and samples<50000 then
        sampleStart=clock_ns()
    else
        sampleStart=nil
    end
end
local function metric(name,value)
    if value~=nil then print(("METRIC,%s,%d"):format(name,value)) end
end
local function heap()
    return math.floor(collectgarbage("count")*1024)
end
local function fileBytes()
    local file=io.open(path,"rb")
    if not file then return nil end
    local bytes=file:seek("end")
    file:close()
    return bytes
end
-- Seed updates using the same bounded transactions for every provider.
local capacity={CAPACITY=true,MAP_LIMIT=true,SPACE_LIMIT=true,DIRTY_LIMIT=true,CHANGE_LIMIT=true,
    ALLOCATION=true,REVISION_LIMIT=true}
local function classify(err)
    return type(err)=="string" and err:match("PERSIST%.([A-Z_]+)") or "UNCLASSIFIED"
end
local shouldSeed=seedOnly or (operation=="update" and not copied)
local seedStart=shouldSeed and clock_ns()
local seedok,seederr=pcall(function()
    if shouldSeed then
        for base=0,n-1,25 do
            local count=math.min(25,n-base)
            c:insertMany(count,function(i,r) fill(base+i,r) end)
            progress("seed",base+count)
        end
    end
end)
local seedElapsed=seedStart and clock_ns()-seedStart or 0
local function perform()
    local options=mode~="atomic" and {job=true,chunkSize=mode=="progressive" and chunk or nil,
        onProgress=extended and sampleProgress or function(event) progress(operation,event.completed) end} or nil
    if seedOnly then return n end
    if operation=="insert" then return c:insertMany(n,fill,options) end
    return c:updateMany(c,function(r) return {value=r.value+1} end,options)
end
local monitor=extended and assert(package.loadlib(arg[11],"lp_measure_allocations"))
local before=db.env.metrics and db.env:metrics() or {}
local diskBefore=extended and seedok and fileBytes()
local heapBefore=extended and seedok and heap()
local cpuStart=extended and seedok and os.clock()
local start=clock_ns()
local ok,result,job,allocations,growth
if seedok and monitor then ok,result,job,allocations,growth=monitor(perform)
elseif seedok then ok,result,job=pcall(perform) else ok,result=false,seederr end
local elapsed=seedok and (clock_ns()-start) or 0
local cpuElapsed=cpuStart and math.floor((os.clock()-cpuStart)*1e9+0.5)
local heapAfter=extended and seedok and heap()
local code=ok and "OK" or classify(result)
if not ok and not capacity[code] then error(result,0) end
local metrics=db.env.metrics and db.env:metrics() or {}
local native=metrics.nativePeak or 0
local bytes=(metrics.bytes or 0)-(before.bytes or 0)
print(("IO,%d,%d"):format((metrics.syncs or 0)-(before.syncs or 0),(metrics.reads or 0)-(before.reads or 0)))
if extended and seedok then
    metric("cpu_ns",cpuElapsed)
    metric("lua_growth_events",allocations)
    metric("lua_growth_bytes",growth)
    metric("lua_heap_before_bytes",heapBefore)
    metric("lua_heap_after_bytes",heapAfter)
    metric("disk_before_bytes",diskBefore)
    metric("disk_after_operation_bytes",fileBytes())
    metric("native_live_before_bytes",before.nativeBytes)
    metric("native_live_after_bytes",metrics.nativeBytes)
    metric("native_cache_limit_pages",metrics.cacheLimit)
    if db.env.limits then metric("native_dirty_limit_pages",db.env:limits().dirtyPages) end
    local counters={native_spills="dirtySpills",native_spill_bytes="spillBytes",
        native_spill_rewrites="spillRewrites",native_buffered_spills="bufferedSpills",
        native_buffered_reads="bufferedReads",native_elided_spills="elidedSpills",
        native_frame_bytes="frameBytes",native_metadata_bytes="metadataBytes"}
    for name,field in pairs(counters) do
        if metrics[field] then metric(name,metrics[field]-before[field]) end
    end
    if mode~="atomic" then
        metric("chunks_committed",chunks)
        metric("chunk_sample_stride",stride)
        if samples>0 then finish_time("chunk",samples) end
    end
    local gcStart=clock_ns()
    collectgarbage("collect")
    local gcElapsed=clock_ns()-gcStart
    metric("lua_heap_after_gc_bytes",heap())
    metric("lua_forced_gc_ns",gcElapsed)
end
-- Scan all rows, checking IDs, values and payloads, including partial progressive failures.
local verifyStart=clock_ns()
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
    assert(result==n and count==n and (operation~="update" or changed==n))
else
    if seedok then
        if mode=="atomic" then assert((operation=="insert" and count==0) or (operation=="update" and count==n and changed==0)) end
        assert(operation~="update" or count==n)
    end
end
assert(#db.errors==0)
print(("PHASE,%d,%d"):format(seedElapsed,clock_ns()-verifyStart))
if db.syncAndClose and opts.provider=="tree" then assert(db:syncAndClose()) else db:close() end
usage(metrics.sqliteHeap or 0,0)
print(("RESULT,%s,%s,%d,%d,%d,%d,%d"):format(ok and "ok" or not seedok and "seed_capacity" or "capacity",code,elapsed,count,changed,native,bytes))
