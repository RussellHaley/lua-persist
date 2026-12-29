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
db:close()
print("PASS compound and cover patch fallback",provider)
