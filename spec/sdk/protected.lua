-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.cpath="./build/?.so;"..package.cpath
local p=require("persist")
-- Empty disposable store. No crypto service is provided or called.
local wrapper=assert(loadfile(arg[1],"t",setmetatable({},{__index=_G})))()
local db=p.open(arg[2],{provider=wrapper})
local c=declare(db,"legacy_contacts",{indexes={"name"}})
assert(not db:capabilities().seek)
local function rejected(f)
    local ok,e=pcall(f)
    assert(not ok and tostring(e):find("PERSIST.PLAN",1,true))
end
assert(c:startsWith("name","A"):explain().fallback=="PERSIST.PLAN")
rejected(function() c:startsWith("name","A"):page(1) end)
rejected(function() c:between("name","A","B"):count() end)
rejected(function() declare(db,"threads",{indexes={{name="inbox",fields={"account","time"}}}}) end)
assert(db.revision==0)
db:close()
print("PASS protected wrapper denies ordered SDK paths")
