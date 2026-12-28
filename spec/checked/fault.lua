-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local p,lab=require("persist"),require("lab")
local path,mode,mask=arg[1],arg[2],tonumber(arg[3])
local opts={provider=mode}
if mode=="tree" then opts.compression="lz4" opts.encryption={keyRef=lab.issue(1)} end
local d=p.open(path,opts)
local c=declare(d,"rows")
if mask==0 then c:insert({id=1,value=42}) end
assert(c:get(1).value==42)
local ok,bits=d:syncAndClose()
assert(ok==(mask==0) and bits==mask and d.closed,tostring(bits))
assert(not pcall(d.syncAndClose,d))
assert(not pcall(c.get,c,1))
d:close()
