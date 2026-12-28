-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.cpath=assert(os.getenv("LUA_CPATH"))
local persist=require("persist")
local path,key,kind,limit=arg[1],arg[2],arg[3],tonumber(arg[4])
local opts={provider="tree",layout="binary",compression="lz4",encryption={keyFile=key}}
if limit and limit>0 then opts.cachePages=limit end
local d=persist.open(path,opts)
local c=declare(d,"messages",{slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}})
local n=100000
local function body(i) return ("station %d at %d "):format(i%64,i):rep(6) end
if kind=="seed" then
    for start=1,n,25 do
        d:transaction(function()
            for i=start,start+24 do c:insert({id=i,body=body(i),stamp=i}) end
        end)
    end
    d:close()
    return
end
local function phase(name,count,fn)
    local before=d.env:metrics()
    for i=1,count do
        local id=fn(i)
        local t=clock_ns()
        local row
        if name=="update" then c:update(id,{body="edited"..id})
        else row=c:get(id) end
        record_time(i,clock_ns()-t)
        if name~="update" then assert(row.stamp==id and row.body==body(id)) end
    end
    finish_time(name,count)
    local after=d.env:metrics()
    print(("CACHE,%d,%d,%d,%d,%d"):format(after.reads-before.reads,
        (after.hits or 0)-(before.hits or 0),after.cachePages or 16,
        after.cacheBytes or 0,after.nativePeak or 0))
    usage(0,after.peakPages)
end
local function hot(i) return n-4095+((i*1093)%4096) end
phase("first",4000,hot)
phase("repeat",4000,hot)
phase("uniform",4000,function(i) return 1+((i*7919)%n) end)
phase("return",4000,hot)
phase("update",100,function(i) return i end)
if d.cacheLimit and d.env.cacheLimit then
    d:cacheLimit(16)
    assert(d.env:metrics().cachePages==16)
end
for i=1,100 do assert(c:get(i).body=="edited"..i) end
d:close()
d=persist.open(path,opts)
c=declare(d,"messages",{slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}})
for i=1,100 do assert(c:get(i).body=="edited"..i) end
d:close()
print("PASS")
