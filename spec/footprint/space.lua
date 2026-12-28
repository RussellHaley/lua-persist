-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local p=require("persist")
local mode,path=arg[1],arg[2]
local unit=arg[4] and 512 or arg[3] and 256 or 4096
local opts={provider=mode,maxBytes=512*1024,trimBytes=unit,compression=arg[3]}
if arg[4] then opts.encryption={keyFile=arg[4]} end
assert(not pcall(p.open,path,{provider=mode,maxBytes=123}))
assert(not pcall(p.open,path,{provider="sqlite",trimBytes=1}))
local d,c
local function reopen()
    if d then d:close() end
    d=p.open(path,opts)
    c=declare(d,"data")
end
reopen()
local initial=d:space().fileBytes
local function check()
    local s=d:space()
    assert(s.unitBytes==unit and s.limitBytes==opts.maxBytes and s.fileBytes<=s.limitBytes)
    assert(s.fileBytes==(s.metadataBytes or 2*unit)+s.liveBytes+s.previousBytes+s.reusableBytes)
    assert(s.tailBytes<=s.reusableBytes and s.trimErrors==0)
    return s
end
local function fill(i,r)
    r.id=i
    local b={}
    for j=1,700 do b[j]=string.char(math.random(0,255)) end
    r.text=table.concat(b)
end
math.randomseed(17)
c:insertMany(60,fill)
local peak=check().fileBytes
assert(peak>initial)
d:transaction(function() for i=2,60 do c:delete(i) end end)
peak=math.max(peak,check().fileBytes)
for i=1,8 do
    c:update(1,{text="value"..i})
    peak=math.max(peak,check().fileBytes)
end
local s=check()
print("SPACE",mode,arg[3] or "classic",initial,peak,s.fileBytes,s.liveBytes,s.previousBytes,s.reusableBytes,s.trims)
assert(s.trims>0 and s.fileBytes<peak)
reopen()
assert(c:count()==1 and c:get(1).text=="value8" and check().fileBytes==s.fileBytes)
d:close()
assert(not pcall(p.open,path,{provider=mode,compression=arg[3],encryption=opts.encryption,maxBytes=5*unit}))
opts.maxBytes=s.fileBytes+unit
d=nil
reopen()
assert(not pcall(c.insertMany,c,100,function(i,r) fill(i+1,r) end))
assert(c:count()==1 and d:space().fileBytes<=opts.maxBytes)
reopen()
assert(c:count()==1 and c:get(1).text=="value8")
d:close()
print("PASS capacity and recovery")
