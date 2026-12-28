-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
dofile("spec/rc3/setup.lua")
local p=require("persist")
local d=p.open(arg[1],{provider="lmdb",mapBytes=4194304})
local c=declare(d,"inbox",{indexes={"time"}})
c:insertMany(100,function(i,r) r.id=i r.time=i r.unread=i==1 end)
local q=c:orderByDescending("time"):requireBounded(16):withStats()
local page=q:page(12)
assert(page.stats.visited==13 and page.stats.primaryFetches==13)
local _,s=c:getMany({1,1,2,101},{stats=true})
assert(s.lookups==4 and s.found==3 and not s.physicalBytes)
local ok,e=d:attempt(function() return q:where("unread",true):page(12) end)
assert(not ok and e.category=="budget" and e.stats.visited==16 and e.stats.returned==0
    and e.stats.primaryFetches==16 and e.stats.decodedBytes>0 and not e.stats.rows)
local calls=0
for i=1,50 do
    local t=clock_ns()
    local sub=q:take(12):subscribe(function() calls=calls+1 end)
    record_time(i,clock_ns()-t)
    assert(sub:statistics().initial.visited==12 and not sub:statistics().refresh)
    sub:close()
end
finish_time("subscribe",50)
local sub=q:take(12):subscribe(function() calls=calls+1 end)
for i=1,50 do
    c:update(1,{time=i+100})
    local t=clock_ns()
    d:dispatch()
    record_time(i,clock_ns()-t)
    assert(sub:statistics().refresh.visited==12 and calls==i)
end
finish_time("refresh",50)
usage(0,0)
print("PASS",s.lookups,e.stats.visited,page.stats.visited)
d:close()
