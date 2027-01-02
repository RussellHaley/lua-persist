-- Setup, forced GC, instrumentation and post-commit verification are outside the timer.
local sim=type(measure)=="function"
local path,key,dataset,op,n,reps,mode,tables=table.unpack(arg or {})
if sim then
    package.path=""
    for file in io.lines("/data/inventory") do
        local mod=file:sub(1,-5):gsub("/",".")
        if mod=="persist.init" then mod="persist" end
        package.preload[mod]=assert(loadfile("/data/"..file,"b"))
    end
    path,key,dataset="/data/store","/data/test.key","/data/case.lua"
    local f=assert(io.open("/data/config"))
    op,n,reps,mode,tables=f:read("l","l","l","l","l")
    f:close()
end
n,reps=tonumber(n),tonumber(reps)
local function observe(q)
    local p=q:explain()
    local route={tostring(p.index or p.operation or (p.scan and "scan") or "primary")}
    for _,j in ipairs(p.joins or {}) do route[#route+1]=j.strategy.."/"..tostring(j.index) end
    for _,r in ipairs(p.related or {}) do route[#route+1]=r.strategy.."/"..tostring(r.index) end
    print("counter","route",table.concat(route," + "))
    return q:withStats()
end
local perform=assert(loadfile(dataset))()
local persist=require("persist")
local db,c
local function open()
    db=persist.open(path,{provider="tree",layout="binary",compression="lz4",
        encryption={keyFile=key},cachePages=32,dirtyPages=32})
    c={}
    for name in tables:gmatch("[^,]+") do c[name]=db:collection(name) end
end
local function clock() if sim then return 0 end return clock_ns() end
local function live()
    if sim then return measure() end
    return math.floor(collectgarbage("count")*1024),memory_peak()
end
local function collect()
    collectgarbage("collect")
    collectgarbage("collect")
end
open()
collect()
local startup=select(2,live())
local function request(phase,stats)
    collect()
    local before=db:cacheStats()
    assert(before.cacheLimit==32)
    local base
    if sim then base=measure(true) else base=memory_reset() end
    local t=clock()
    local v,s=perform(c,op,n,stats and observe or nil,db,phase)
    local elapsed=clock()-t
    local _,peak=live()
    local after=db:cacheStats()
    if phase=="write" then
        assert(db:syncAndClose())
        db,c=nil,nil
        open()
        v=perform(c,op,n,false,db,"verify")
    else
        assert(after.bytes==before.bytes and after.syncs==before.syncs)
    end
    print("result",phase,elapsed,table.concat(v,","))
    if stats and type(s)=="table" then
        for _,k in ipairs({"index","visited","indexOnly","primaryFetches","decodedBytes","indexSeeks","relatedProbes","streaming","groups","bitmapBytes","pages","returned","primaryScan"}) do
            if s[k]~=nil then print("counter",k,tostring(s[k])) end
        end
    end
    local reads,hits,evictions=after.reads-before.reads,after.hits-before.hits,after.evictions-before.evictions
    local written,syncs=after.bytes-before.bytes,after.syncs-before.syncs
    v,s,before=nil,nil,nil
    collect()
    local retained=live()
    print("work",phase,base,peak,retained,after.nativePeak,reads,hits,evictions,written,syncs,after.peakPages,startup)
end
if mode=="write" then request("write",false)
else
    request("first",false)
    for i=1,reps do request("warm",false) end
    if not sim and mode~="cap" then request("stats",true) end
end
if not sim then usage(0,db:cacheStats().peakPages) end
db:close()
