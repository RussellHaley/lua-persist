-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local key=arg[2]
local lab=not key and require("lab")
local opt={provider="tree",layout="binary",compression="lz4",
    encryption=key and {keyFile=key} or {keyRef=lab.issue(1)}}
local path=arg[1]
local function denied(code,f,...)
    local ok,e=pcall(f,...)
    assert(not ok and tostring(e):find("PERSIST."..code,1,true),tostring(e))
end
local function open()
    local d=p.open(path,opt)
    assert(d:capabilities().limits.dirtyPages==34 and d:cacheStats().cacheLimit==32)
    return d,declare(d,"data",{slot=1,fields={{"body","bytes"}}})
end
opt.cachePages=48
denied("CACHE_LIMIT",open)
opt.cachePages=nil
local d,c=open()
denied("ALLOCATION",open)
denied("CACHE_LIMIT",d.cacheLimit,d,48)
assert(d:cacheStats().cacheLimit==32)
local value="unique-TEST-1234"..("A"):rep(600)
c:insert({id=1,body=value})
local row=c:get(1)
local mod=require("lp_native")
if mod.marker then assert(mod.marker(0)>0 and mod.marker(1)>0) end
d:cacheLimit(32,true)
if mod.marker then assert(mod.marker(0)+mod.marker(1)==0) end
assert(c:get(1).body==value)
denied("DIRTY_LIMIT",d.transaction,d,function()
    for i=2,210 do c:insert({id=i,body=("x"):rep(1400)}) end
end)
assert(c:count()==1 and d:syncAndClose())
if mod.empty then assert(mod.empty()) end
d,c=open()
assert(c:count()==1 and c:get(1).body==value)
for j=0,19 do
    c:insertMany(10,function(i,r) r.id=1+i+j*10 r.body=value end)
end
for i=1,2000 do assert(c:get(1+(i*73)%201).body==value) end
local m=d:cacheStats()
assert(m.cachePages==32 and m.growthFailures==0 and m.nativePeak<384*1024)
d:cacheLimit(16,true)
assert(d:cacheStats().cachePages==16)
if mod.marker then assert(mod.marker(0)+mod.marker(1)==0) end
assert(c:get(1).body==row.body)
if lab then
    lab.revoke(1)
    denied("DENIED",c.get,c,1)
    if mod.marker then assert(mod.marker(0)+mod.marker(1)==0) end
    d:close()
else assert(d:syncAndClose()) end
if mod.empty then assert(mod.empty()) end
print("PASS RAM32 bounds, overflow rollback, reopen, growth, purge, release")
