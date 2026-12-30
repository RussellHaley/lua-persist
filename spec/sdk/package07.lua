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
    for _,name in ipairs({"persist.jobs","persist.bulk","persist.stream","persist.index","persist.tuner"}) do
        assert(not package.searchpath(name,package.path),name)
    end
    print("PASS sensitive inventory")
    return
end
local db=p.open(path,{provider="tree",layout="binary"})
assert(db:capabilities().provider=="tree")
local c=db:create("items",{slot=1,fields={{"name","bytes"}}})
c:insert({id=1,name="first"})
assert(c:get(1).name=="first")
c:update(1,{name="second"})
assert(db:syncAndClose())
local options={provider="ptree",layout="binary"}
db=p.open(path,options)
assert(options.provider=="ptree" and db:capabilities().provider=="ptree")
assert(db:collection("items"):get(1).name=="second")
db:collection("items"):update(1,{name="third"})
assert(db:syncAndClose())
db=p.open(path,{provider="tree",layout="binary"})
assert(db:collection("items"):get(1).name=="third")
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
