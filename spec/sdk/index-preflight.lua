local persist=require("persist")
local index=require("persist.index")
local provider,path,mode,key=table.unpack(arg)
local options={provider=provider,layout="binary",dirtyPages=16}
if key then options.compression,options.encryption="lz4",{keyFile=key} end
local db=persist.open(path,options)
local c=db:create("items",{slot=1,fields={{"rank","integer"},{"label","bytes"}},indexes={"rank"}})
local n=87
for i=1,n do c:insert({id=i,rank=i,label=string.rep("p",80)}) end
local failures,events={},{}
local request={
    operation="change",collection="items",name="rank",definition={field="rank",cover={"label"}},
    preflight=true,adaptive=true,
    onProgress=function(e) events[#events+1]=e end,
    onError=function(e) failures[#failures+1]=e end,
}
if mode=="workspace" then
    request.workspace=persist.open(path.."-workspace",options)
elseif mode=="alternating" then
    request.workspace=function() return persist.open(path.."-workspace",options) end
end

local function fails(code,fn,...)
    local ok,err=pcall(fn,...)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end

local rev=db.revision
local metrics=db.env:metrics()
local function unchanged()
    local after=db.env:metrics()
    assert(db.revision==rev and after.bytes==metrics.bytes and after.syncs==metrics.syncs)
    assert(db:_read(function(t)
        return not t:get("!index-rebuild") and not t:get("!index-schema")
            and t:get("format")==db.format
    end))
end

local s=index.start(db,request)
assert(s.phase=="preflight" and s.scanned==0 and s.estimatedBytes==0)
assert(events[1].id==s.id and events[1].status=="started")
unchanged()
fails("INDEX_MAINTENANCE",c.update,c,1,{rank=0})
fails("INDEX_MAINTENANCE",index.start,db,"items","rank")
fails("OVERSIZED",index.step,db,{rows=5,bytes=1})
assert(failures[1].id==s.id and failures[1].phase=="preflight"
    and failures[1].certainty=="none" and failures[1].resumable)
assert(index.status(db).scanned==0)
s=index.step(db,{rows=3,bytes=4096})
assert(s.phase=="preflight" and s.scanned==3 and s.rows==3 and s.estimatedBytes>0)
assert(events[#events].completed==3)
s=index.cancel(db)
assert(s.done and s.cancelled and not s.published and index.status(db)==nil)
unchanged()

s=index.start(db,request)
assert(index.step(db,{rows=1}).scanned==1)
unchanged()
db:close()
db=persist.open(path,options)
c=db:collection("items")
assert(not index.status(db))
metrics=db.env:metrics()
unchanged()

s=index.start(db,request)
local id=s.id
local scanned,bytesLimited=0,false
repeat
    s=index.step(db,{rows=6,bytes=650})
    assert(s.id==id and s.rows<=6 and s.bytes<=650 and s.scanned==scanned+s.rows)
    scanned=s.scanned
    if s.phase=="preflight" then
        assert(s.rows>=1)
        bytesLimited=bytesLimited or s.rows<6
        unchanged()
    end
until s.phase~="preflight"
assert(bytesLimited and s.phase=="build" and s.scanned==n and s.total==n and db.revision==rev+1)

local larger=false
local steps=0
repeat
    s=index.step(db,{rows=31,bytes=32768})
    assert(not s.paused and s.rowLimit<=31 and s.rows<=s.rowLimit and s.bytes<=32768)
    larger=larger or s.rowLimit>20
    steps=steps+1
    assert(steps<100)
until s.done
assert(larger and s.published and s.built==n and s.verified==n)
assert(c:where("rank",7):select("label"):first()==string.rep("p",80))
db:close()
if type(request.workspace)=="table" then request.workspace:close() end
print("PASS incremental index preflight and adaptive steps",provider,mode)
