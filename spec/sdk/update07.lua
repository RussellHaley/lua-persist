-- A changed field may feed several indexes. Only independent slots bypass staging.
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local ix=require("persist.index")
local provider,path,key=table.unpack(arg)
local opts={provider=provider,layout="binary"}
if key then opts.encryption={keyFile=key} opts.compression="lz4" opts.dirtyPages=32 end
local db=p.open(path,opts)
local c=db:create("items",{slot=1,fields={{"grp","integer"},{"stamp","integer"},{"body","bytes"},
    {"seen","boolean"},{"label","bytes","optional"}},
    indexes={"stamp",{name="timeline",fields={"grp","stamp"},compact=true}},
    cover={stamp={"label"}}})
local function verify()
    for _,name in ipairs({"timeline","stamp"}) do
        local report,token
        repeat
            report,token=ix.check(db,{collection="items",name=name},{rows=13},token)
        until report.done
        assert(report.ok)
    end
end
c:insertMany(150,function(i,r)
    r.id,r.grp,r.stamp,r.body,r.seen=i,i%7,i,"body",false
end)
c:insert({id="tail",grp=1,stamp=151,body="body",seen=false})
local calls=0
local function change(r)
    calls=calls+1
    assert(r.id==(calls==151 and "tail" or calls))
    if calls>1 then assert(c:get(calls-1).seen) end
    r.grp=1000
    if calls%3==0 then return {seen=true,stamp=r.stamp+1000,label="updated"} end
    if calls%3==1 then return {seen=true,body="a longer body"} end
    return {seen=true,grp=9,label="fresh"}
end
assert(c:updateMany(c,change)==151 and calls==151)
local rev=db.revision
assert(c:updateMany(c,function() return {seen=true} end)==0 and db.revision==rev)
assert(c:get(1).grp==1 and c:get(1).body=="a longer body")
assert(c:where("stamp",1003):select("label"):first()=="updated")
verify()
assert(not pcall(c.updateMany,c,c,function(r)
    if r.id==51 then return {seen=false,stamp="bad"} end
    return {seen=false}
end))
assert(db.revision==rev and c:get(1).seen)
local job
assert(not pcall(c.updateMany,c,c,function(r)
    if r.id==41 then error("interrupt") end
    return {seen=false}
end,{job=true,chunkSize=20,onProgress=function(e) job=e.id end}))
assert(db:jobStatus(job).completed==40)
db:close()
db=p.open(path,opts)
c=db:collection("items")
assert(c:updateMany(c,function() return {seen=false} end,{job=job,chunkSize=20})==151)
assert(c:where("seen",false):count()==151)
verify()
local old,oldRevision=c:getWithRevision("tail")
local updateRevision=db.revision+1
db:transaction(function()
    assert(c:update("tail",{stamp=2000})==updateRevision)
    assert(c:get("tail").stamp==2000)
    assert(c:update("tail",{stamp=old.stamp})==oldRevision)
end)
assert(db.revision==updateRevision-1 and c:where("stamp",2000):count()==0)
verify()
db:transaction(function()
    assert(c:update("tail",{grp=99,stamp=2000,label="committed"})==updateRevision)
    assert(c:update(1,{label="integer cover"})==updateRevision)
end)
db:close()
db=p.open(path,opts)
c=db:collection("items")
assert(c:get("tail").grp==99 and c:where("stamp",2000):select("label"):first()=="committed")
assert(c:where("stamp",1):select("label"):first()=="integer cover")
verify()
db:close()
print("PASS compound and cover patch fallback",provider)

-- Exercise both integer encodings, rebuilt namespaces and a moving payload.
-- Cross the short-key cutoffs in both directions, including extreme signed IDs.
local rebuild=require("persist.index_rebuild")
local numbers={-2147483647-1,-1,0,63,64,255,256,4095,4096,2147483647}
for slot=2,3 do
    local pair=slot==3
    local name="keys"..slot
    local index=pair and "pair" or "stamp"
    db=p.open(path,opts)
    c=db:create(name,{slot=slot,fields={{"body","bytes"},{"stamp","integer"},{"grp","integer"}},
        indexes={pair and {name=index,fields={"grp","stamp"},compact=true} or index}})
    c:insertMany(#numbers,function(i,r)
        r.id,r.body,r.stamp,r.grp=numbers[i],"b",numbers[i],numbers[#numbers-i+1]
    end)
    local function checkKeys()
        local report,token
        repeat report,token=ix.check(db,{collection=name,name=index},{rows=3},token) until report.done
        assert(report.ok)
    end
    local function swap(r)
        local a,b=r.grp,r.stamp
        r.grp,r.stamp=0,0
        return {stamp=a,grp=b,body="a longer value"}
    end
    assert(c:updateMany(c,swap)==#numbers)
    checkKeys()
    local revision=db.revision
    assert(c:updateMany(c,function(r) return {stamp=r.stamp,grp=r.grp} end)==0)
    assert(not pcall(c.updateMany,c,c,function(r)
        if r.id==256 then return {stamp=false} end
        return {stamp=88}
    end))
    assert(db.revision==revision and c:get(-1).stamp==4096)
    checkKeys()
    rebuild.start(db,name,index)
    repeat local result=rebuild.step(db,{rows=4}) until result.done
    db:close()
    db=p.open(path,opts)
    c=db:collection(name)
    if pair then
        -- A native bulk insert must follow the rebuilt prefix, and text
        -- primary keys still use the general index codec.
        assert(c:insertMany(2,function(i,r)
            r.id,r.body,r.grp,r.stamp=i==1 and 701 or "text","new",64,-1
        end)==2)
        checkKeys()
        c:delete(701)
        c:delete("text")
    end
    assert(c:updateMany(c,swap,{job=true,chunkSize=3})==#numbers)
    for i,id in ipairs(numbers) do
        local row=c:get(id)
        assert(row.stamp==id and row.grp==numbers[#numbers-i+1] and row.body=="a longer value")
    end
    checkKeys()
    db:close()
end
print("PASS native scalar and compound rekeys",provider)
