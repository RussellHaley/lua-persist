-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.cpath="./build/?.so;"..package.cpath
local p=require("persist")
local step=require("persist.rebuild")
local mode,path=arg[1],arg[2]
local a=p.open(path,{provider=mode=="sqlite" and "memory" or mode})
local src=declare(a,"items")
src:insertMany(27,function(i,r) r.id=i r.a=i%3 r.b=27-i end)
local function open()
    local d=p.open(path.."-new",{provider=mode,layout="binary"})
    return d,declare(d,"items",{slot=1,fields={{"a","integer"},{"b","integer"}},
        indexes={{name="ab",fields={"a","b"}}}})
end
local b,dst=open()
assert(not step(src,dst,"one",7))
assert(not pcall(step,src,dst,"other",7))
local insert=dst.insert
dst.insert=function(self,row)
    if row.id==10 then error("interrupt") end
    return insert(self,row)
end
assert(not pcall(step,src,dst,"one",7))
dst.insert=nil
assert(dst:count()==7)
if mode~="memory" then b:close() b,dst=open() end
for i=1,4 do
    local done,n=step(src,dst,"one",7)
    assert(done==(i==4) and n==math.min(27,(i+1)*7))
end
assert(dst:where("a",0):orderBy("b"):first().id==27)
src:update(1,{b=77})
assert(not pcall(step,src,dst,"one",7))
a:close() b:close()
print("PASS offline resume",mode)
