local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local persist=require("persist")
local codec=require("persist.codec")
local provider,path,key=arg[1],arg[2],arg[3]
local options={provider=provider,layout="binary"}
if key then options.encryption={keyFile=key} options.compression="lz4" end
local db=persist.open(path,options)
local native=provider=="tree" or provider=="mapped"
local low,high,text=-2147483647-1,2147483647,"binary\0\255"
local c=db:create("rows",{slot=1,fields={{"name","bytes"},{"flag","boolean"},
    {"reading","float"},{"note","bytes","optional"}}})
for _,id in ipairs({low,high,text}) do
    c:insert({id=id,name="note\0",flag=false,reading=-0.0})
end
local legacy=db:create("legacy",{slot=2,codec="legacy"})
legacy:insert({id=1,data={inner="old"}})

local callback=db.env.getMany
local attempts,hits=0,0
if native then
    assert(callback)
    function db.env:getMany(...)
        attempts=attempts+1
        local rows,found,bytes=callback(self,...)
        if rows then hits=hits+1 end
        return rows,found,bytes
    end
end
local function fails(code,fn)
    local ok,err=pcall(fn)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
local function equal(a,b)
    assert(codec.encode(a)==codec.encode(b))
end

local empty,initial=c:getMany({},{stats=true})
assert(#empty==0 and initial.lookups==0 and initial.found==0 and initial.decodedBytes==0 and initial.physicalBytes==false)
local ids={high,0,low,high}
for i=5,256 do ids[i]=i%2==0 and low or i end
local rows,stats=c:getMany(ids,{stats=true})
assert(#rows==256 and stats.lookups==256 and stats.found==129 and stats.decodedBytes>0 and stats.physicalBytes==false)
for i,id in ipairs(ids) do
    local result=rows[i]
    assert(result.id==id and result.found==(id==high or id==low))
    if result.found then
        assert(result.value.id==id and result.value.name=="note\0" and not result.value.flag and result.value.note==nil)
        assert(1/result.value.reading==-math.huge)
    else assert(result.value==nil) end
end
assert(rows[1].value~=rows[4].value)
rows[1].value.name="detached"
assert(rows[4].value.name=="note\0" and c:get(high).name=="note\0")
if native then
    local wrapper=db.env.getMany
    db.env.getMany=nil
    local portable,details=c:getMany(ids,{stats=true})
    rows[1].value.name="note\0"
    equal(rows,portable)
    equal(stats,details)
    db.env.getMany=wrapper
    assert(attempts==2 and hits==2)
end

local mixed=c:getMany({high,text,low,text})
assert(mixed[2].value.id==text and mixed[4].value~=mixed[2].value)
assert(legacy:getMany({1})[1].value.data.inner=="old")
fails("INTEGER",function() c:getMany({1.5}) end)
fails("INTEGER",function() c:getMany({1.0}) end)
if math.maxinteger>2147483647 then fails("INTEGER",function() c:getMany({math.maxinteger}) end) end
fails("ID",function() c:getMany({false}) end)
fails("BATCH",function() c:getMany({[2]=1}) end)
fails("BATCH",function() c:getMany({[257]=1}) end)
if native then assert(hits==2) end

-- Shared long (>40 byte, non-interned) string values across batch rows and GC stress.
local sharedA,sharedB=string.rep("A",96),string.rep("B",96)
for i=1,40 do
    c:insert({id=2000+i,name=i%2==0 and sharedA or sharedB,flag=i%3==0,reading=i*0.5,
        note=string.format("unique-note-%d-%s",i,string.rep("z",64))})
end
local longIds={}
for i=1,120 do longIds[i]=2001+((i*37)%40) end
for _,gcStep in ipairs({false,true}) do
    local nativeRows=c:getMany(longIds)
    if native then
        local wrapper=db.env.getMany
        db.env.getMany=nil
        local portableRows=c:getMany(longIds)
        db.env.getMany=wrapper
        equal(nativeRows,portableRows)
    end
    for i,id in ipairs(longIds) do
        assert(nativeRows[i].found and nativeRows[i].id==id and nativeRows[i].value.note:sub(1,12)=="unique-note-")
        if i>1 then assert(nativeRows[i].value~=nativeRows[i-1].value) end
    end
    if gcStep then collectgarbage("collect") end
end
local missLong=c:getMany({2001,999999,2002,2003},{stats=true})
assert(missLong[1].found and not missLong[2].found and missLong[2].value==nil and missLong[4].found)

local before=attempts
db:transaction(function()
    c:update(high,{name="staged",flag=true})
    local entries,details=c:getMany({high,0},{stats=true})
    assert(entries[1].value.name=="staged" and entries[1].value.flag and not entries[2].found and details.found==1)
end)
assert(attempts==before and c:get(high).name=="staged")

if native then
    local tx=db.env:begin(true)
    local primary=c.prefix..c.key(high)
    local raw=tx:get(primary)
    tx:put(primary,raw:sub(1,-2))
    tx:commit()
    fails("FORMAT",function() c:getMany({low,high}) end)
    tx=db.env:begin(true)
    tx:put(primary,raw)
    tx:commit()
end
db:close()
if provider~="memory" then
    db=persist.open(path,options)
    assert(db:collection("rows"):getMany({high})[1].value.name=="staged")
    db:close()
end
print("PASS compact native batches and portable fallback",provider)
