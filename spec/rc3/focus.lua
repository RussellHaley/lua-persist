-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
dofile("spec/rc3/setup.lua")
local p=require("persist")
local function open(scope)
    local d=p.open(arg[1],{provider="lmdb",scope=scope,mapBytes=4194304})
    local c=declare(d,"threads",{indexes={"time"}})
    return d,c,c:where("account",1):orderByDescending("time"):requireBounded(32)
end
local d,c,q=open("operator1")
c:insertMany(100,function(i,r) r.id=i r.time=i r.account=1 end)
local wallet=declare(d,"wallet")
-- Keep only trusted IDs and current view state. Reauthorize before using these.
local function refresh(plan,id)
    local fresh=plan:page(12)
    for pos,row in ipairs(fresh.rows) do if row.id==id then return fresh,pos end end
    return fresh,false
end
for i=1,50 do
    local a=q:page(12)
    wallet:insert({id=i})
    local t=clock_ns()
    local ok,failure=d:attempt(function() return q:after(a.next):page(12) end)
    assert(not ok and failure.category=="stale")
    local fresh,pos=refresh(q,96)
    assert(pos==5 and fresh.rows[pos].id==96)
    record_time(i,clock_ns()-t)
end
finish_time("restore",50)
local token=q:page(12).next
local later=q:after(token):page(12)
assert(later.rows[1].id==88)
wallet:insert({id=51})
local _,pos=refresh(q,88)
assert(not pos)
c:update(96,{account=2})
local _,moved=refresh(q,96)
assert(not moved)
d:close()
d,c,q=open("operator2")
assert(not pcall(function() q:after(token):page(12) end))
d:close()
usage(0,0)
print("PASS",50)
