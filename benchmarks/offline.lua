-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Separate maintenance study. The standard CRUD contract is unchanged.
local p=require("persist")
local maintenance=require("persist.maintenance")
local native=require("lp_native")
local mode,root,key,n,fixture=arg[1],arg[2],arg[3],tonumber(arg[4]),arg[5]
assert(native.internalCacheLimit==32)
local opts={provider="tree",layout="binary",compression="lz4",encryption={keyFile=key}}
local function open(path, candidate)
    local db=p.open(path,opts)
    assert(db:cacheStats().cacheLimit==32 and db:capabilities().limits.dirtyPages==34)
    local indexes={"stamp"}
    if candidate then indexes[2]={name="peerStamp",fields={"peer","stamp"},compact=true} end
    local c=declare(db,"messages",{slot=2,indexes=indexes,fields={
        {"stamp","integer"},{"peer","integer"},{"read","boolean"},{"body","bytes"}}})
    return db,c,path
end
if mode=="seed" then
    local f=assert(io.open(fixture,"rb"))
    local bodies={}
    for i=0,63 do bodies[i]=assert(f:read(96)) end
    f:close()
    local db,c=open(root,false)
    for start=1,n,25 do
        db:transaction(function()
            for id=start,math.min(start+24,n) do
                c:insert({id=id,stamp=id,peer=id%1000,read=false,body=bodies[id%64]})
            end
        end)
    end
    assert(c:count()==n and db:syncAndClose())
    return
end
local peakNative,peakLua,bytes,steps=0,0,0,0
local function factory(path,candidate)
    return function()
        local db,c,id=open(path,candidate)
        local close=db.syncAndClose
        function db:syncAndClose()
            local m=self.env:metrics()
            peakNative=math.max(peakNative,m.nativePeak or 0)
            peakLua=math.max(peakLua,collectgarbage("count")*1024)
            bytes=bytes+(m.bytes or 0)
            return close(self)
        end
        return db,c,id
    end
end
local source,target=factory(root,false),factory(root.."-candidate",true)
local start=native.clock()
local phase
while true do
    local r=maintenance.step(source,target,"offline-study",
        {rows=20,visits=100,bytes=262144,reserve=function() return true end},function() return true end)
    steps=steps+1
    if r.phase~=phase then
        phase=r.phase
        print(("PHASE %s %d"):format(phase or "verified",(native.clock()-start)%2000000000))
        io.flush()
    end
    if r.verified then assert(r.rows==n) break end
end
print(("RESULT steps=%d native_peak=%d lua_sample_peak=%d issued_bytes=%d elapsed_us=%d")
    :format(steps,peakNative,peakLua,bytes,(native.clock()-start)%2000000000))
