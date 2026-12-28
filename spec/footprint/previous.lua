-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua"
local d=require("persist").open(arg[2],{provider=arg[1],compression=arg[3]})
local c=declare(d,"data")
assert(d.revision==9 and c:count()==1 and c:get(1).text=="value7")
d:close()
print("PASS previous root after trim",arg[1],arg[3] or "classic")
