-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Numeric CRUD contract 1. Invoked by numeric_crud.py in a fresh host runner.
-- Arguments: engine subtype path key population. Fractions are exactly representable.
package.path="./?.lua;./?/init.lua"
package.cpath="./build/host/?.so"
local engine,kind,path,key,n=arg[1],arg[2],arg[3],arg[4],assert(tonumber(arg[5]))
assert(kind=="integer" or kind=="float")
local tree=engine=="compact" or engine=="lz4" or engine=="aes" or engine=="mbedtls"
if engine=="aes" then package.cpath="./build/host/pool/?.so;"..package.cpath end
if engine=="mbedtls" then package.cpath="./build/host/pool-mbedtls/?.so;"..package.cpath end
local p=require("persist")
local opts={provider=tree and "tree" or engine,layout="binary"}
if engine=="aes" or engine=="mbedtls" or engine=="lz4" then opts.compression="lz4" end
if engine=="aes" or engine=="mbedtls" then opts.encryption={keyFile=key} end
local schema={slot=1,indexes={"stamp"},fields={{"stamp","integer"},{"value",kind}}}
local db,c
local sqlitePeak,peakPages=0,0
local function open()
    db=p.open(path,opts)
    c=declare(db,"samples",schema)
end
local function close()
    if db.env.metrics then
        local m=db.env:metrics()
        sqlitePeak=math.max(sqlitePeak,m.sqliteHeap or 0)
        peakPages=math.max(peakPages,m.peakPages or 0)
    end
    if tree then assert(db:syncAndClose()) else db:close() end
end
local function reopen() close() open() end
local function value(id,edited)
    local v=edited and -id or id
    if kind=="float" then return v+0.25 end
    return v*4+1
end
local function row(id,edited) return {id=id,stamp=id,value=value(id,edited)} end
local function check(r,id,edited)
    assert(r and r.id==id and r.stamp==id and r.value==value(id,edited))
    assert(math.type(r.value)==kind)
end
local function timed(name,count,fn,validate)
    for i=1,count do
        local start=clock_ns()
        local result=fn(i)
        record_time(i,clock_ns()-start)
        if validate then validate(result,i) end
    end
    finish_time(name,count)
end
local function size(stage)
    -- Logical length of the main data file, excluding auxiliary lock/journal files.
    local f=assert(io.open(path,"rb"))
    local bytes=assert(f:seek("end"))
    f:close()
    print(string.format("SIZE,%s,%d",stage,bytes))
end
open()
for first=1,n,25 do
    local count=math.min(25,n-first+1)
    c:insertMany(count,function(i,r)
        local id=first+i-1
        r.id=id r.stamp=id r.value=value(id,false)
    end)
end
assert(c:count()==n)
size("seeded")
reopen()
for i=1,n do check(c:get(i),i,false) end
local ids={}
local rng=8913
for i=1,100 do
    rng=(rng*1664525+1013904223)&0xffffffff
    ids[i]=1+((rng*n)>>32)
end
timed("get",500,function(i) return c:get(ids[(i-1)%100+1]) end,
    function(r,i) check(r,ids[(i-1)%100+1],false) end)
timed("latest20",100,function()
    return c:orderByDescending("stamp"):take(20):toTable()
end,function(rows)
    assert(#rows==20)
    for j=1,20 do check(rows[j],n-j+1,false) end
end)
timed("many100",40,function() return c:getMany(ids) end,function(rows)
    assert(#rows==100)
    for i,id in ipairs(ids) do
        assert(rows[i].found and rows[i].id==id)
        check(rows[i].value,id,false)
    end
end)
local count=100
timed("create1",count,function(i) return c:insert(row(n+i,false)) end)
reopen()
assert(c:count()==n+count)
for i=1,count do check(c:get(n+i),n+i,false) end
timed("update1",count,function(i) return c:update(n+i,{value=value(n+i,true)}) end)
reopen()
for i=1,count do check(c:get(n+i),n+i,true) end
size("updated")
timed("delete1",count,function(i) return c:delete(n+i) end)
reopen()
assert(c:count()==n)
for i=1,count do assert(c:get(n+i)==nil) end
for i=1,n do check(c:get(i),i,false) end
size("deleted")
close()
usage(sqlitePeak,peakPages)
print("PASS")
