-- Disposable regular-index comparison. See indexed07.c for the SQLite control.
local engine,path,key,kind,n=table.unpack(arg)
n=assert(tonumber(n))
package.path="./?.lua;./?/init.lua"
local module=engine=="mbedtls" and "pool-mbedtls" or engine=="openssl" and "pool" or nil
package.cpath=(module and "./build/host/"..module.."/?.so;" or "").."./build/host/?.so"
local persist=require("persist")
local opts={provider="tree",layout="binary",cachePages=32}
if module then
    opts.compression="lz4"
    opts.encryption={keyFile=key}
    opts.dirtyPages=32
end
local fields={{"grp","integer"},{"stamp","integer"},{"value","integer"},{"body","bytes"}}
local indexes=kind=="scalar" and {"stamp"} or kind=="compound" and
    {{name="by_key",fields={"grp","stamp"},compact=true}} or nil
local db=persist.open(path,opts)
local c=db:create("items",{slot=1,indexes=indexes,fields=fields})
local function row(r,id,keyValue,value)
    assert(r.id==id and r.grp==id%64 and r.stamp==keyValue and r.value==value)
    assert(r.body==("%08d-message"):format(id))
end
local fieldsIO={"bytes","syncs","reads","frameWrites","frameBytes","metadataBytes","dirtySpills","spillBytes","spillRewrites"}
local function reportIO(name,before)
    local after=db.env:metrics()
    local out={"TRAFFIC",name}
    for _,k in ipairs(fieldsIO) do out[#out+1]=after[k] and after[k]-before[k] or "" end
    out[#out+1]=after.nativePeak
    out[#out+1]=after.peakPages
    out[#out+1],out[#out+2]="",""
    for _,k in ipairs({"bufferedSpills","bufferedReads","elidedSpills"}) do
        out[#out+1]=after[k] and after[k]-before[k] or ""
    end
    print(table.concat(out,","))
end
local function measure(name,fn)
    local before=db.env:metrics()
    local start=clock_ns()
    assert(fn()==n)
    local elapsed=clock_ns()-start
    reportIO(name,before)
    record_time(1,elapsed)
    finish_time(name,1)
end
measure("insert",function()
    return c:insertMany(n,function(i,r)
        r.id,r.grp,r.stamp,r.value,r.body=i,i%64,i,0,("%08d-message"):format(i)
    end)
end)
if kind=="scalar" then
    assert(c:where("stamp",1):requireIndex():explain().index=="stamp")
    for i=1,3000 do
        local id=1+(i*7919)%n
        local start=clock_ns()
        row(c:where("stamp",id):requireIndex():first(),id,id,0)
        record_time(i,clock_ns()-start)
    end
    finish_time("point",3000)
elseif kind=="compound" then
    local function query(group)
        return c:where("grp",group):orderByDescending("stamp"):take(20):requireIndex()
    end
    assert(query(1):explain().index=="by_key")
    for i=1,600 do
        local group=(i*17)%64
        local highest=n-(n+64-group)%64
        local start=clock_ns()
        local rows=query(group):toTable()
        assert(#rows==20)
        for j,r in ipairs(rows) do
            local id=highest-(j-1)*64
            row(r,id,id,0)
        end
        record_time(i,clock_ns()-start)
    end
    finish_time("latest20",600)
end
measure("update_value",function()
    return c:updateMany(c,function() return {value=1} end)
end)
measure("update_key",function()
    return c:updateMany(c,function(r) return {stamp=r.stamp+n} end)
end)
assert(db:syncAndClose())
db=persist.open(path,opts)
c=db:collection("items")
assert(c:each(function(r,id) row(r,id,id+n,1) end)==n)
if kind~="none" then
    -- Verify the new keys through the SDK, including historical releases.
    local seen=0
    for group=0,(kind=="scalar" and 0 or 63) do
        local q=kind=="scalar" and c:orderBy("stamp") or c:where("grp",group):orderBy("stamp")
        local last=0
        q:requireIndex():each(function(r)
            assert(r.id>last and (kind=="scalar" or r.grp==group))
            last,seen=r.id,seen+1
            row(r,r.id,r.id+n,1)
        end)
    end
    assert(seen==n)
end
if os.getenv("LP_MEASURE_WRITES") then
    measure("delete",function()
        db:transaction(function()
            for i=1,n do c:delete(i) end
        end)
        return n
    end)
    assert(db:syncAndClose())
    db=persist.open(path,opts)
    assert(db:collection("items"):count()==0)
end
assert(db:syncAndClose())
usage(0,0)
print("PASS")
