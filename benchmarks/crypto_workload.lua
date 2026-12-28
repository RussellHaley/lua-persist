-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Shared synthetic LPS3 workload for the Mac and NuttX provider comparison.
-- Arguments: provider label, disposable database path, row count, trial.
-- The NuttX runner provides crypto_keyref, clock_ns and bench_sample.
local provider,path,n=arg[1],arg[2],assert(tonumber(arg[3]))
assert(provider and path and n>=1000 and n%25==0)
local persist=require("persist")
local key=crypto_keyref or require("crypto_provider").key(provider)
local schema={slot=1,indexes={"stamp"},fields={
    {"stamp","integer"},{"peer","integer"},{"read","boolean"},{"body","bytes"},
}}
local opts={provider="tree",layout="binary",cachePages=32,compression="lz4",encryption={keyRef=key}}
local db,c
local function open()
    db=persist.open(path,opts)
    assert(db:cacheStats().cacheLimit==32)
    c=declare(db,"messages",schema)
end
local function close()
    assert(db:syncAndClose())
end
local function reopen()
    close()
    open()
end

local bodies={}
for i=0,63 do
    local prefix=("Meet at station %d, bring the keys. "):format(i)
    if i%4==0 then
        local hex,state={},732+i
        for j=1,96 do
            state=(state*1664525+1013904223)&0xffffffff
            hex[j]=("%x"):format(state>>28)
        end
        prefix=table.concat(hex)
    end
    bodies[i]=prefix..(" "):rep(96-#prefix)
end
local function fill(row,id)
    row.id,row.stamp,row.peer,row.read,row.body=id,id,id%1000,false,bodies[id%64]
    return row
end
local function check(row,id,read)
    assert(row and row.id==id and row.stamp==id and row.peer==id%1000 and
        row.read==(read or false) and row.body==bodies[id%64])
end
local function length()
    local handle=assert(io.open(path,"rb"))
    local bytes=assert(handle:seek("end"))
    assert(handle:close())
    return bytes
end
local function resources(phase)
    local stats=db:cacheStats()
    print(("RESOURCE,%s,%d,%d,%d,%d,%d,%d,%d"):format(phase,stats.nativeBytes,stats.nativePeak,
        stats.cacheBytes,stats.reads,stats.hits,length(),math.floor(collectgarbage("count")*1024)))
    if bench_sample then bench_sample(phase) end
end
local function measure(name,count,work,verify)
    local elapsed,seconds,total={},0,0
    for i=1,count do
        local start=clock_ns()
        local result=work(i)
        -- The handset Lua integer is 32-bit. Keep durations modulo 2^31
        -- and accumulate seconds and nanoseconds separately.
        local duration=(clock_ns()-start)&0x7fffffff
        elapsed[i]=duration
        total=total+duration%1000000000
        seconds=seconds+duration//1000000000+total//1000000000
        total=total%1000000000
        if verify then verify(result,i) end
    end
    table.sort(elapsed)
    local function percentile(p)
        return elapsed[(count*p+99)//100]
    end
    local total_ns=seconds>0 and ("%d%09d"):format(seconds,total) or tostring(total)
    print(("TIME,%s,%d,%s,%d,%d,%d,%d"):format(name,count,total_ns,percentile(50),percentile(95),
        percentile(99),elapsed[count]))
    resources(name)
end
local function random_batches()
    local batches,state={},8913
    for batch=1,40 do
        local ids={}
        for j=1,100 do
            state=(state*1664525+1013904223)&0xffffffff
            ids[j]=1+((state&0x7fffffff)%n)
        end
        batches[batch]=ids
    end
    return batches
end

open()
measure("seed25",n//25,function(batch)
    return c:insertMany(25,function(i,row) fill(row,(batch-1)*25+i) end)
end)
reopen()
assert(c:count()==n)
local function point_id(i) return 1+i*7919%n end
measure("get",500,function(i) return c:get(point_id(i)) end,
    function(row,i) check(row,point_id(i)) end)
local latest=c:orderByDescending("stamp"):take(20)
measure("latest20",100,function() return latest:toTable() end,function(rows)
    assert(#rows==20)
    for i=1,20 do check(rows[i],n-i+1) end
end)
local batches=random_batches()
measure("many100",40,function(i) return c:getMany(batches[i]) end,function(rows,i)
    assert(#rows==100)
    for j,id in ipairs(batches[i]) do
        assert(rows[j].found and rows[j].id==id)
        check(rows[j].value,id)
    end
end)
local writes=100
measure("create1",writes,function(i) return c:insert(fill({},n+i)) end)
reopen()
assert(c:count()==n+writes)
for i=1,writes do check(c:get(n+i),n+i) end
measure("update1",writes,function(i) return c:update(n+i,{read=true}) end)
reopen()
for i=1,writes do check(c:get(n+i),n+i,true) end
measure("delete1",writes,function(i) return c:delete(n+i) end)
reopen()
assert(c:count()==n)
for i=1,writes do assert(c:get(n+i)==nil) end
for i=1,n do check(c:get(i),i) end
resources("verified")
close()
if not crypto_keyref then
    local stats=require("crypto_provider").stats()
    print(("PROVIDER,%d,%d"):format(stats.fixture_bytes,stats.frames))
end
if usage then usage(0,0) end
print("PASS")
