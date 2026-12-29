-- Disposable regular-index comparison. See indexed07.c for the SQLite control.
local engine,path,key,kind,n,mode,profile=table.unpack(arg)
n=assert(tonumber(n))
assert(math.type(n)=="integer" and n>=1280 and n<=10000000)
local filtered=mode=="--filtered"
local pc=profile=="pc"
assert(not pc or engine=="openssl")
package.path="./?.lua;./?/init.lua"
local module=engine=="mbedtls" and "pool-mbedtls" or engine=="openssl" and not pc and "pool" or nil
package.cpath=(module and "./build/host/"..module.."/?.so;" or "").."./build/host/?.so"
local persist=require("persist")
local opts={provider="tree",layout="binary",cachePages=pc and 256 or 32}
if engine~="native" then
    opts.compression="lz4"
    opts.encryption={keyFile=key}
    opts.dirtyPages=pc and 64 or 32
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
local function measure(name,fn,expected)
    local before=db.env:metrics()
    local start=clock_ns()
    assert(fn()==(expected or n))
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

local expectedRows={}
local finalRevision
if filtered then
    local baseRevision=db.revision
    local matchId,rejectId,missId=n//4,n//2,n+1
    local low,high=n*3//4,n*3//4+19
    local function updateExact(name,id,group,expected)
        local calls=0
        measure(name,function()
            return c:updateMany(c:where("grp",group):where("id",id),function(r)
                calls=calls+1
                row(r,id,id+n,1)
                return {value=2}
            end)
        end,expected)
        assert(calls==expected)
    end
    updateExact("update_id_match",matchId,matchId%64,1)
    assert(db.revision==baseRevision+1)
    expectedRows[matchId]={value=2,revision=baseRevision+1}
    expectedRows[rejectId]={value=1,revision=baseRevision}
    updateExact("update_id_reject",rejectId,(rejectId+1)%64,0)
    assert(db.revision==baseRevision+1)
    updateExact("update_id_miss",missId,missId%64,0)
    assert(db.revision==baseRevision+1)

    local nextId=low
    measure("update_id_range",function()
        return c:updateMany(c:between("id",low,high),function(r)
            row(r,nextId,nextId+n,1)
            nextId=nextId+1
            return {value=3}
        end)
    end,high-low+1)
    assert(nextId==high+1 and db.revision==baseRevision+2)
    for id=low,high do expectedRows[id]={value=3,revision=baseRevision+2} end
    expectedRows[low-1]={value=1,revision=baseRevision}
    expectedRows[high+1]={value=1,revision=baseRevision}

    local before=db.env:metrics()
    for i=1,30 do
        local id=1+((i-1)*n)//30
        assert(not expectedRows[id])
        local start=clock_ns()
        local revision=c:update(id,{value=4})
        record_time(i,clock_ns()-start)
        assert(revision==baseRevision+2+i)
        expectedRows[id]={value=4,revision=revision}
    end
    reportIO("update_single",before)
    finish_time("update_single",30)
    finalRevision=baseRevision+32
end

assert(db:syncAndClose())
db=persist.open(path,opts)
c=db:collection("items")
local function checkUpdated(r,id)
    local expected=expectedRows[id]
    row(r,id,id+n,expected and expected.value or 1)
end
local seen=0
assert(c:each(function(r,id)
    seen=seen+1
    assert(id==seen)
    checkUpdated(r,id)
end)==n)
if filtered then
    assert(db.revision==finalRevision and not c:getWithRevision(n+1))
    for id,expected in pairs(expectedRows) do
        local r,revision=c:getWithRevision(id)
        checkUpdated(r,id)
        assert(revision==expected.revision)
    end
end
if kind~="none" then
    -- Verify the new keys through the SDK, including historical releases.
    local seen=0
    for group=0,(kind=="scalar" and 0 or 63) do
        local q=kind=="scalar" and c:orderBy("stamp") or c:where("grp",group):orderBy("stamp")
        local last=0
        q:requireIndex():each(function(r)
            assert(r.id>last and (kind=="scalar" or r.grp==group))
            last,seen=r.id,seen+1
            checkUpdated(r,r.id)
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
