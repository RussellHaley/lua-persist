-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua"
package.cpath="./build/five/?.so;./build/?.so"
local persist=require("persist")
local mode,path,n=arg[1],arg[2],tonumber(arg[3]) or 100000
local clock=require("lp_native").clock
local function elapsed(t) return (clock()-t)%2000000000 end
local opts={provider=mode,layout="binary"}
local schema={slot=1,indexes={"peer",{name="inbox",fields={"account","archived","activity"}}},
    fields={{"peer","integer"},{"account","integer"},{"archived","boolean"},{"activity","integer"},{"unread","boolean"}}}
if arg[4]=="cost" then
    schema.indexes[2].compact=true
    schema.counts={{unread=true},{unread=true,archived=false,account=1}}
end
local function open()
    local d=persist.open(path,opts)
    return d,declare(d,"threads",schema)
end
local d,c=open()
local function account(i) return i%5==0 and 1 or (i%7==0 and 2 or 3) end
local function activity(i) return (i*73%10007)//9 end
local function fill(i,r)
    r.id=i r.peer=i*2 r.account=account(i) r.archived=i%13==0 r.activity=activity(i) r.unread=i%4==0
end
local start=clock()
for k=0,n-1,40 do
    c:insertMany(math.min(40,n-k),function(j,r) fill(k+j,r) end)
end
local insert=elapsed(start)
local write=d.env.metrics and d.env:metrics().bytes or -1
d:close()
local ref={}
for i=1,n do if account(i)==1 and i%13~=0 then ref[#ref+1]=i end end
table.sort(ref,function(a,b)
    local x,y=activity(a),activity(b)
    if x==y then return a>b end
    return x>y
end)
start=clock()
d,c=open()
local reopen=elapsed(start)
local q=c:where("account",1):where("archived",false):orderByDescending("activity"):thenByDescending("id")
    :select({"id","peer","activity","unread"}):requireIndex():requireBounded(64):withStats()
local max,total,fetches,bytes,latencies=0,0,0,0,{}
local function read(query,offset)
    local t=clock()
    local page=query:page(12)
    local us=elapsed(t)
    latencies[#latencies+1]=us
    assert(#page.rows==math.min(12,#ref-offset) and page.stats.visited<=13)
    max=math.max(max,page.stats.visited)
    total=total+page.stats.visited
    fetches=fetches+page.stats.primaryFetches
    bytes=bytes+page.stats.decodedBytes
    for i,r in ipairs(page.rows) do
        local id=ref[offset+i]
        assert(id==r.id and r.peer==2*id and r.activity==activity(id) and r.unread==(id%4==0) and r.account==nil)
    end
    return page
end
local page=read(q,0)
local cold=latencies[1]
local offset=0
while page.next do
    offset=offset+12
    assert(offset<#ref)
    page=read(q:after(page.next),offset)
end
assert(offset+#page.rows==#ref)
while page.previous do
    offset=offset-12
    assert(offset>=0)
    page=read(q:before(page.previous),offset)
end
assert(offset==0)
local ok,err=pcall(function() q:where("peer",-1):page(12) end)
assert(not ok and err:find("PERSIST.BUDGET",1,true))
if arg[4]=="cost" then
    local count=0
    for _,id in ipairs(ref) do if id%4==0 then count=count+1 end end
    local badge=c:where("unread",true)
    assert(badge:count()==n//4 and badge:where("account",1):where("archived",false):count()==count)
end
local stats=d.env.metrics and d.env:metrics() or {}
table.sort(latencies)
usage(stats.sqliteHeap or 0,stats.peakPages or 0)
print("PASS",mode,n,#ref,#latencies,max,total,fetches,bytes,cold,latencies[#latencies//2],latencies[math.ceil(#latencies*.95)],latencies[#latencies],insert,reopen,write,stats.reads or -1)
d:close()
