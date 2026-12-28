-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath="./build/?.so;"..package.cpath
local p=require("persist")
local opts={provider=arg[1],layout="binary",compression=arg[3]}
local schema={slot=1,indexes={{name="grouped",fields={"group","time"},compact=true},
    {name="names",fields={"group","label"},compact=true},
    {name="old",fields={"time","group"}}},
    fields={{"group","integer"},{"time","integer"},{"label","bytes"}}}
local d=p.open(arg[2],opts)
local c=declare(d,"events",schema)
local values={-2147483647-1,-99,-1,0,1,63,64,255,256,4095,4096,65535,65536,2147483647}
local ids={}
for i,v in ipairs(values) do
    local id=i%2==0 and "id\0"..i or i
    ids[i]=id
    c:insert({id=id,group=1,time=v,label="a\0"..string.char(i)})
end
local q=c:where("group",1):orderBy("time"):requireIndex()
assert(q:explain().compact)
for i,v in ipairs(values) do
    local r=q:between("time",v,v):page(1)
    assert(#r.rows==1 and r.rows[1].id==ids[i] and not r.next)
end
local a=q:page(7)
local b=q:after(a.next):page(7)
local back=q:before(b.previous):page(7)
for i=1,7 do assert(a.rows[i].id==ids[i] and b.rows[i].id==ids[i+7] and back.rows[i].id==ids[i]) end
assert(c:where("group",1):startsWith("label","a\0"):count()==#ids)
assert(c:where("time",63):orderBy("group"):first().id==ids[6])
assert(q:between("time",63,4096,{includeLow=false,includeHigh=false}):count()==4)
c:update(ids[6],{time=66})
c:delete(ids[7])
assert(q:between("time",63,66):count()==1)
d:close()
if opts.provider~="memory" then
    d=p.open(arg[2],opts)
    schema.indexes[1].compact=nil
    assert(not pcall(d.collection,d,"events",schema))
    schema.indexes[1].compact=true
    assert(declare(d,"events",schema):where("group",1):orderBy("time"):count()==13)
    d:close()
end
print("PASS dense",opts.provider)
