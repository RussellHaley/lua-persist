-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.cpath="./build/?.so;"..package.cpath
local p=require("persist")
local m=require("persist.maintenance")
local mode,path,key=arg[1],arg[2],arg[3]
local function open(path,layout)
    local db=p.open(path,{provider=mode,layout=layout,compression=key and "lz4",encryption=key and {keyFile=key}})
    local opts=layout=="binary" and {slot=1,fields={{"a","integer"},{"b","bytes"},{"reading","float"}},
        indexes={"a",{name="ab",fields={"a","b"},compact=true}},
        cover={a={"b","reading"}},counts={{a=0}}} or
        {indexes={"a",{name="ab",fields={"a","b"}}},counts={{a=0}}}
    return db,declare(db,"items",opts),path
end
local a,c=open(path,"classic")
a:transaction(function()
    for i=-3,12 do c:insert({id=i,a=i%3,b="x\0"..i,reading=i+0.25}) end
end)
if key then
    assert(a:cacheStats().cacheLimit==32 and a:capabilities().limits.dirtyPages==34)
    local ok,err=pcall(open,path.."-other","binary")
    assert(not ok and tostring(err):find("PERSIST.ALLOCATION",1,true),tostring(err))
end
a:close()
local src=function() return open(path,"classic") end
local dst=function() return open(path.."-candidate","binary") end
local budget={rows=3,visits=8,bytes=4096,reserve=function() return true end}
local links=function() return true end
local function step() return m.step(src,dst,"frozen-1",budget,links) end
local result
for i=1,500 do
    result=step()
    if result.verified then break end
end
assert(result.verified and result.rows==16)
local b,d=dst()
assert(d:count()==16 and d:where("a",0):count()==6)
assert(d:where("a",0):select("reading"):first()==-2.75)
b:close()
local state,done
for i=1,200 do
    done,state=m.audit(src,dst,"frozen-1",budget,links,state)
    if done then break end
end
assert(done and state.count==16)
assert(not pcall(m.step,src,dst,"wrong",budget,links))
a,c=src()
c:update(0,{b="changed"})
a:close()
assert(not pcall(step))
print("PASS verified offline maintenance",mode)
