-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local p=require("persist")
local path,key,task=arg[1],arg[2],arg[3]
local e=key=="opaque" and {keyRef=require("lab").issue(1)} or {keyFile=key}
local opts={provider="tree",compression="lz4",layout="binary",cachePages=256,encryption=e}
local schema={slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}}
local function open()
    local d=p.open(path,opts)
    return d,declare(d,"messages",schema)
end
local d,c=open()
c:insertMany(30,function(i,r) r.id=i r.body=("a"):rep(1200) r.stamp=i end)
local n=task=="open" and 150 or 1500
local bad={id=100,stamp=100,body=("a"):rep(1800)}
local good={id=100,stamp=100,body=("a"):rep(1500)}
local function fail() c:insert(bad) end
local function loop(fn)
    for i=1,n do
        local t=clock_ns()
        local ok=fn()
        record_time(i,clock_ns()-t)
        assert(ok)
    end
end
if task=="open" then
    loop(function() d:close() d,c=open() return d end)
elseif task=="failure" then
    loop(function()
        local ok,err=d:attempt(fail)
        return not ok and err.certainty=="aborted" and (not err.code or err.code=="VALUE_LIMIT")
    end)
    assert(not c:get(100))
elseif task=="limits" then
    loop(function() return d:capabilities().limits.keyBytes==256 end)
elseif task=="preflight" then
    loop(function() return c:preflight(good).fits end)
elseif task=="writer" or task=="ordinary" then
    d:transaction(function()
        c:insert(good)
        local q=c:where("stamp",100):requireIndex():select("id")
        if task=="writer" then q=q:requireBounded(1) end
        loop(function() return q:first()==100 end)
    end)
end
finish_time(task,n)
local m=d:cacheStats()
print("NATIVE,"..m.nativePeak)
usage(0,m.peakPages)
d:close()
print("PASS")
