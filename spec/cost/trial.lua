-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root,variant,path,mode=arg[1],arg[2],arg[3],arg[4]
local n=tonumber(arg[5])
package.path=root.."/?.lua;"..root.."/?/init.lua"
package.cpath="build/study/?.so;build/five/?.so"
local p=require("persist")
local opts={provider="tree",layout="binary"}
if mode=="lz4" then opts.compression="lz4" end
local spec={name="inbox",fields={"account","archived","activity"}}
if variant=="dense" or variant=="both" then spec.compact=true end
local schema={slot=1,indexes={"peer",spec},
    fields={{"peer","integer"},{"account","integer"},{"archived","boolean"},{"activity","integer"},{"unread","boolean"}}}
if variant=="badge" or variant=="both" then schema.counts={{unread=true}} end
local function open()
    local d=p.open(path,opts)
    return d,declare(d,"threads",schema)
end
local db,c=open()
local function metrics() return db.env:metrics() end
local start=clock_ns()
for k=0,n-1,40 do
    c:insertMany(40,function(j,r)
        local i=k+j
        r.id=i r.peer=i*2 r.account=i%5==0 and 1 or (i%7==0 and 2 or 3)
        r.archived=i%13==0 r.activity=(i*73%10007)//9 r.unread=i%4==0
    end)
end
local load=clock_ns()-start
local heap=phase()
local m=metrics()
local file=db:space().fileBytes
db:close()
collectgarbage()
db,c=open()
local q=c:where("account",1):where("archived",false):orderByDescending("activity")
    :select({"id","peer","activity","unread"}):requireIndex():requireBounded(64):withStats()
local function sample(op,times,f)
    collectgarbage()
    local reads=metrics().reads
    phase()
    for i=1,times do
        local t=clock_ns()
        f(i)
        record_time(i,clock_ns()-t)
    end
    local peak=phase()
    finish_time(op,times)
    print("PHASE,"..op..","..peak..","..(metrics().reads-reads))
end
local first=q:page(12)
assert(first.stats.visited==13)
sample("inbox",100,function()
    local a=q:page(12)
    assert(#a.rows==12 and a.rows[1].id==first.rows[1].id)
end)
local badge=c:where("unread",true)
sample("count",11,function() assert(badge:count()==n//4) end)
local before=metrics().bytes
sample("toggle",100,function(i) c:update(i*4,{unread=false}) end)
local delta=metrics().bytes-before
assert(badge:count()==n//4-100)
local seen=0
local sub=badge:subscribe(function(e) seen=e.new end,{mode="count"})
local dispatch={}
for i=1,7 do
    c:update(i*4,{unread=true})
    local t=clock_ns()
    db:dispatch()
    dispatch[i]=clock_ns()-t
    assert(seen==n//4-100+i)
end
for i,t in ipairs(dispatch) do record_time(i,t) end
finish_time("notify",7)
sub:close()
db:close()
db,c=open()
assert(c:where("unread",true):count()==n//4-93)
db:close()
usage(0,m.peakPages)
print(table.concat({"DATA",load,m.bytes,m.syncs,file,heap,m.peakPages,m.workspace,delta,first.rows[1].id},","))
