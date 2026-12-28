-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua"
local p=require("persist")
local opts={provider="tree",layout="binary",compression="lz4",mergeLeaves=true}
local schema={slot=1,fields={{"phone","integer"}},indexes={"phone"}}
local d=p.open(partition,opts)
assert(not pcall(p.open,partition,opts))
local c=declare(d,"people",schema)
c:insertMany(80,function(i,x) x.id=i x.phone=300+i end)
assert(d:space().fixedMedia and d:space().unitBytes==512)
d:close()
d=p.open(partition,opts)
c=declare(d,"people",schema)
assert(c:where("phone",341):requireIndex():first().id==41 and c:get(40).phone==340)
assert(#c:orderByDescending("phone"):take(20):toTable()==20)
d:close()
print("PASS Lua device reopen and query")
