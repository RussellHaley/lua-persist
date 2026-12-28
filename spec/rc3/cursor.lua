-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
dofile("spec/rc3/setup.lua")
local p=require("persist")
local d=p.open(arg[1],{provider=testProtected,mapBytes=4194304})
local c=declare(d,"legacy_contacts",{indexes={"name"}})
c:insertMany(120,function(i,r) r.id=i r.name=i%2==0 and "A" or "B" r.active=i%4==0 end)
local q=c:where("name","A"):requireIndex():select({"id","active"}):withStats():requireBounded(12)
assert(q:explain().fallback=="cursor" and not d:capabilities().seek)
local function run()
    local a,s=q:take(12):toTable()
    assert(#a==12 and s.visited==12 and s.primaryFetches==12)
    for i,r in ipairs(a) do assert(r.id==i*2 and r.active==(i%2==0) and not r.name) end
end
run()
local function expect(category,fn)
    local ok,e=d:attempt(fn)
    assert(not ok and e.category==category)
end
expect("plan",function() q:page(12) end)
expect("plan",function() q:startsWith("name","A"):count() end)
expect("budget",function() q:where("active",true):take(12):toTable() end)
expect("budget",function() q:requireBounded(60):count() end)
assert(q:requireBounded(61):count()==60)
for i=1,100 do local t=clock_ns() run() record_time(i,clock_ns()-t) end
finish_time("exact",100)
usage(0,0)
print("PASS",d.revision)
d:close()
