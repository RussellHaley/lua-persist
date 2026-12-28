-- Synthetic lifecycle, separate from matched v2. No application files or credentials.
package.path="./?.lua;./?/init.lua"
local crypto=os.getenv("LP_BENCH_CRYPTO") or "mbedtls"
assert(crypto=="mbedtls" or crypto=="openssl")
package.cpath=(crypto=="mbedtls" and "./build/host/pool-mbedtls/?.so" or "./build/host/pool/?.so")
local p=require("persist")
local path=arg[1]
local opts={provider="tree",compression="lz4",layout="binary",encryption={keyFile=arg[2]},trimBytes=512}
local schema={slot=1,fields={{"stamp","integer"},{"body","bytes"},{"seen","boolean"}},indexes={"stamp","seen"}}
local db,c
local function open(first)
    db=p.open(path,opts)
    assert(db:cacheStats().cacheLimit==32)
    c=first and db:create("items",schema) or db:collection("items")
end
local function close() assert(db:syncAndClose()) end
local function phase(name,n,work,prepare)
    local before=collectgarbage("count")
    for i=1,n do
        if prepare then prepare(i) end
        local start=clock_ns()
        work(i)
        record_time(i,clock_ns()-start)
    end
    finish_time(name,n)
    local m=db.env:metrics()
    local heap=collectgarbage("count")
    local start=clock_ns()
    collectgarbage("collect")
    local elapsed=clock_ns()-start
    print(string.format("STATE,%s,%d,%d,%d,%d,%d,%d,%d",name,math.floor(before*1024),math.floor(heap*1024),
          math.floor(collectgarbage("count")*1024),elapsed,m.nativePeak,m.bytes,db:space().fileBytes))
end
open(true)
phase("growth25",40,function(b)
    c:insertMany(25,function(i,r)
        r.id=(b-1)*25+i
        r.stamp=r.id
        r.body=("record-"..r.id):rep(24)
        r.seen=r.id%2==0
    end)
end)
assert(c:count()==1000)
phase("reopen",20,function() close() open() end)
local function lookup() assert(c:get(1000).stamp==1000) end
phase("cold",100,lookup,function() db:cacheLimit(32,true) end)
phase("warm",100,lookup)
phase("count",30,function() assert(c:count()==1000) end)
phase("filtered",30,function() assert(c:where("seen",true):requireIndex():count()==500) end)
phase("range",30,function()
    local rows=c:orderByDescending("stamp"):requireIndex():take(20):toTable()
    assert(#rows==20 and rows[1].id==1000 and rows[20].id==981)
end)
phase("rollback",100,function()
    local ok,err=pcall(db.transaction,db,function() c:delete(999) error("abort-fixture") end)
    assert(not ok and tostring(err):find("abort-fixture",1,true) and c:get(999))
end)
phase("autocommit",50,function(i)c:update(1000,{body="auto"..i}) end)
phase("draft",50,function(i)
    local d=c:edit(1000)
    d.body="draft"..i
    assert(p.isDirty(d))
    p.save(d)
end)
local deliveries=0
local sub=c:orderByDescending("stamp"):take(20):subscribe(function()
    deliveries=deliveries+1
end,{initial=true})
db:dispatch()
assert(deliveries==1)
phase("observe",50,function(i)
    c:update(1000,{body="view"..i})
    assert(db:dispatch()==1 and deliveries==i+1)
end)
sub:close()
phase("delete10",90,function(b)
    db:transaction(function()
        for i=1,10 do c:delete((b-1)*10+i) end
    end)
end)
assert(c:count()==100)
phase("compact",1,function()
    for i=1,2000 do if db:compactStep(4) then return end end
    error("compaction did not converge")
end)
close()
open()
assert(c:count()==100 and c:get(1000).body=="view50" and not c:get(900))
assert(db:space().trimErrors==0)
local peak=db.env:metrics().peakPages
close()
local guard={live=true}
function guard:authority() return "trial" end
function guard:valid(token) return token==1 and self.live end
function guard:authorize(req) return req.collection=="items" or req.operation=="maintenance" end
opts.policy=guard
local owner=p.open(path,opts)
local function fetch(d) return d:collection("items"):get(1000) end
for _,allowed in ipairs({true,false}) do
    guard.live=allowed
    for i=1,100 do
        local start=clock_ns()
        local ok,result=owner:request(1,fetch)
        record_time(i,clock_ns()-start)
        assert(ok==allowed)
        if ok then assert(result.body=="view50") else assert(result.code=="DENIED") end
    end
    local name=allowed and "authorized" or "denied"
    finish_time(name,100)
    print("STATE,"..name..",-1,-1,-1,-1,-1,-1,-1")
end
assert(owner:syncAndClose())
usage(0,peak)
print("PASS")
