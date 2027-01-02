-- Run with package root, native module directory and disposable database path.
local root,native,path,profile=table.unpack(arg)
assert(root and native and path and profile)
package.path=root.."/?.lua;"..root.."/?/init.lua"
package.cpath=native.."/?.so;"..native.."/?.dll"
local existing=io.open(path,"rb")
if existing then existing:close(); error("Disposable database path must not exist") end
local p=require("persist")
if profile=="sensitive" then
    -- The trusted host must run the sensitive session fixture separately.
    for _,name in ipairs({"persist.query.relations","persist.query.joins","persist.query.keys","persist.query.aggregate","persist.query.groups","persist.query.sets","persist.jobs","persist.bulk","persist.stream","persist.index","persist.tuner"}) do
        assert(not package.searchpath(name,package.path),name)
    end
    print("PASS sensitive inventory")
    return
end
local db=p.open(path,{provider="tree",layout="binary"})
local c=db:create("items",{slot=1,fields={{"name","bytes"}}})
c:insert({id=1,name="first"})
assert(c:get(1).name=="first")
c:update(1,{name="second"})
assert(db:syncAndClose())
db=p.open(path,{provider="tree",layout="binary"})
local items=db:collection("items")
assert(items:get(1).name=="second")
local function unloaded(...)
    for _,name in ipairs{...} do assert(not package.loaded["persist.query."..name],name) end
end
assert(items:where("id",1):first().name=="second")
unloaded("planner","executor","pagination","relations","joins","keys","aggregate","groups","sets")
assert(items:sum("id")==1)
unloaded("planner","executor","pagination","relations","joins","groups","sets")
assert(items:join(items,"id"):count()==1)
unloaded("pagination","relations","groups","sets")
assert(items:countBy("name").second==1)
unloaded("sets","pagination","relations")
assert(items:distinct("name"):first()=="second")
unloaded("pagination","relations")
assert(items:orderBy("id"):page(1).rows[1].name=="second")
unloaded("relations")
assert(items:updateMany({name="third"}):where("id",1):execute()==1)
assert(items:get(1).name=="third")
assert(items:where("id",items):count()==1 and package.loaded["persist.query.relations"])
assert(db:syncAndClose())
if profile=="maintenance" or profile=="full" then
    for _,name in ipairs({"persist.index","persist.maintenance","persist.generation","persist.upgrade","persist.rebuild"}) do
        assert(require(name))
    end
else
    for _,name in ipairs({"persist.index","persist.maintenance","persist.generation","persist.tuner","persist.providers.lmdb"}) do
        local f=package.searchpath(name,package.path)
        assert(not f,name)
    end
end
print("PASS "..profile)
