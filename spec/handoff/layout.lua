-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local p,lab=require("persist"),require("lab")
local root=arg[1].."/"
local function opts(gen,layout)
    return {provider="tree",compression="lz4",encryption={keyRef=lab.issue(gen)},layout=layout or "binary",cachePages=256}
end
local invalid=opts(1)
invalid.maxBytes=8388608+256
local ok,e=p.tryOpen(root.."oversize",invalid)
assert(not ok and e.code=="SPACE_LIMIT")
local d=p.open(root.."classic",opts(1,"classic"))
local receipt=string.rep("R",120)
local r=declare(d,"receipt_history")
local report=r:preflight({id=receipt})
assert(not report.fits and report.code=="KEY_LIMIT" and report.keyBytes>256 and r:count()==0)
d:close()
d=p.open(root.."binary",opts(1))
local lim=d:capabilities().limits
assert(lim.keyBytes==256 and lim.valueBytes==1728 and lim.dirtyPages==128 and lim.framed
    and ((lim.largeVolume and lim.volumeBytes==3221225472.0 and lim.limitBytes==3221225472.0 and lim.unitBytes==512)
        or (lim.largeVolume==nil and lim.volumeBytes==8388608 and lim.limitBytes==8388608 and lim.unitBytes==256)))
local c=declare(d,"receipt_history",{slot=1,fields={{"body","bytes"}}})
local worst={id=("\0"):rep(120),body="accepted"}
assert(c:preflight(worst).fits)
c:insert(worst)
assert(c:get(worst.id).body==worst.body)
local max={id=("R"):rep(250),body="boundary"}
assert(c:preflight(max).keyBytes==256)
c:insert(max)
assert(c:get(max.id).body=="boundary")
assert(not c:preflight({id=max.id.."x",body="x"}).fits)
local drafts=declare(d,"drafts",{slot=2,fields={{"draft","bytes"},{"reply","bytes"}}})
local row={id=1,draft=("a"):rep(1200),reply=("b"):rep(512)}
local fit=drafts:preflight(row)
assert(fit.fits)
drafts:insert(row)
row.reply=row.reply..("x"):rep(30)
assert(not drafts:preflight(row).fits and #drafts:get(1).reply==512)
local parts=declare(d,"photo",{slot=3,fields={{"data","bytes"}}})
local function replace(byte,stop)
    d:transaction(function()
        for i=1,8 do
            local data=byte:rep(1500)
            if parts:get(i) then parts:update(i,{data=data}) else parts:insert({id=i,data=data}) end
            if i==stop then error("stop") end
        end
    end)
end
replace("a")
assert(not pcall(replace,"b",5))
for i=1,8 do assert(parts:get(i).data==("a"):rep(1500)) end
replace("c")
d:close()
d=p.open(root.."binary",opts(1))
parts=declare(d,"photo",{slot=3,fields={{"data","bytes"}}})
for i=1,8 do assert(parts:get(i).data==("c"):rep(1500)) end
d:close()
print("PASS receipt 120 raw and 256 encoded, draft+reply",fit.valueBytes,"8-chunk atomic replacement")
local paths={lab.device(1),lab.device(2)}
local function load(i)
    local db=p.open(paths[i],opts(i))
    local limits=db:capabilities().limits
    assert(limits.fixedMedia and limits.limitBytes==16777216 and limits.unitBytes==512)
    return db,declare(db,"payloads",{slot=1,fields={{"data","bytes"}}})
end
local a,source=load(1)
local b=load(2)
math.randomseed(357)
local function chunk()
    local data={}
    for i=1,375 do data[i]=string.pack(">i4",math.random(0,2147483647)) end
    return table.concat(data)
end
for j=0,199 do
    source:insertMany(30,function(i,v) v.id=j*30+i v.data=chunk() end)
end
assert(a:space().liveBytes>8388608)
local copy=require("persist.generation")
repeat
    local done,n=copy(a,b,{"payloads"},"large-copy-1",30,function() return true end)
    if n==3000 then b:close() b=load(2) end
    if done then assert(n==6000) end
until done
b:close()
local dest
b,dest=load(2)
assert(b:space().liveBytes>8388608 and dest:count()==6000)
for i=1,6000 do assert(dest:get(i).data==source:get(i).data) end
print("PASS resumed verified encrypted copy bytes",a:space().liveBytes,b:space().liveBytes)
a:close() b:close()
