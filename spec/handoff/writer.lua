-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local opts
if arg[2]=="protected" then
    dofile("spec/rc3/setup.lua")
    opts={provider=testProtected,mapBytes=4194304}
elseif arg[2] then opts={provider=arg[2]}
else opts={provider="tree",compression="lz4",encryption={keyRef=require("lab").issue(1)}} end
local p=require("persist")
local d=p.open(arg[1],opts)
local c=declare(d,"legacy_contacts",{indexes={"name"}})
local function search(name,budget)
    return c:where("name",name):requireIndex():requireBounded(budget):select({"id","active"}):withStats()
end
d:transaction(function()
    c:insert({id=1,name="A",active=false})
    assert(search("A",1):first().id==1 and not search("B",1):any())
    c:update(1,{name="B"})
    assert(not search("A",1):first() and search("B",1):first().id==1)
    c:delete(1)
    assert(not search("B",1):first())
    c:insert({id=2,name="C",active=false})
    c:insert({id=3,name="C",active=true})
    local rows,s=search("C",2):take(2):toTable()
    assert(#rows==2 and s.visited==2 and rows[2].active and not rows[1].name)
end)
for _,caught in ipairs({false,true}) do
    local ok,e=d:attempt(function()
        d:transaction(function()
            c:insert({id=4,name="D",active=true})
            local function exhaust() return search("C",1):where("active",true):first() end
            if caught then assert(not pcall(exhaust)) else exhaust() end
        end)
    end)
    assert(not ok and e.certainty=="aborted" and not c:get(4))
    if not caught then assert(e.category=="budget" and e.stats.visited==1) end
end
for _,fn in ipairs({
    function() search("C",5):page(1) end,
    function() c:where("active",true):requireBounded(1):first() end,
    function() search("C",5):orderBy("name"):first() end,
    function() search("C",5):select(function(r) return r end):first() end
}) do
    assert(not pcall(d.transaction,d,fn))
end
d:transaction(function()
    local q=search("C",2)
    for i=1,1000 do
        local t=clock_ns()
        local row=q:where("active",true):first()
        record_time(i,clock_ns()-t)
        assert(row.id==3)
    end
end)
finish_time("admission",1000)
usage(0,0)
d:close()
d=p.open(arg[1],opts)
if arg[2]~="memory" then
    c=declare(d,"legacy_contacts",{indexes={"name"}})
    assert(not c:get(4) and c:count()==2)
end
d:close()
print("PASS writer pending insert, edit, delete, hit, miss, exhaustion, caught abort and restart")
