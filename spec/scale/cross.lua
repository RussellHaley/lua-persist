-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local path,phase,n=arg[1],arg[2],tonumber(arg[3])
local e=arg[4] and {keyFile=arg[4]} or {keyRef=require("lab").issue(1)}
local d=p.open(path,{provider="tree",layout="binary",compression="lz4",largeVolume=true,encryption=e})
local c=declare(d,"items",{slot=1,fields={{"body","bytes"}}})
local s=d:space()
assert(s.fileBytes>2147483648.0 and s.limitBytes==3221225472.0)
local function verify(id)
    local body=c:get(id).body
    assert(#body==1500 and string.unpack(">I4",body,1497)==id)
end
for i=1,n-1,17033 do verify(i) end
if phase=="sim" then
    verify(n)
    c:update(n,{body="NuttX large offset commit"})
else assert(c:get(n).body=="NuttX large offset commit") end
assert(d:syncAndClose())
print("PASS",phase,s.fileBytes,s.limitBytes,n)
