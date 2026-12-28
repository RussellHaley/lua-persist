-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local provider,path=arg[1],arg[2]
local opts={provider=provider,layout="binary",notifications={maxChanges=2}}
local schema={slot=1,indexes={"group"},fields={
    {"group","integer"},{"number","integer"},{"reading","float"},{"flag","boolean"},
    {"body","bytes"},{"note","bytes","optional"},
}}
local db,c
local function open()
    db=p.open(path,opts)
    c=declare(db,"records",schema)
end
open()

local lo,hi=-2147483647-1,2147483647
local ids={lo,0,hi}
for _,id in ipairs(ids) do
    c:insert({id=id,group=1,number=0,reading=0.0,flag=false,body="original"})
end

-- Two changes fill the transaction limit. The last patch is a no-op.
local rows={}
local rev=db.revision
assert(c:updateMany(c,function(r)
    local id=r.id
    assert(c:get(id).body=="original")
    if id==0 then assert(c:get(lo).number==lo) end
    rows[id]=r
    r.id,r.group,r.body,r.note=42,7,"local","local"
    return {number=id==hi and 0 or id==lo and lo or hi}
end)==2)
assert(db.revision==rev+1 and rows[lo]~=rows[0] and rows[0]~=rows[hi])
for _,id in ipairs(ids) do
    assert(rows[id].body=="local")
    rows[id].body="later"
    local stored=c:get(id)
    assert(stored.id==id and stored.group==1 and stored.body=="original" and stored.note==nil)
    assert(stored.number==(id==hi and 0 or id==lo and lo or hi))
end

-- Returning nil discards input edits, even to the primary ID.
rev=db.revision
assert(c:updateMany(c,function(r) r.id,r.number=42,17 end)==0)
assert(db.revision==rev and c:get(lo).number==lo)

-- Single fields and a multi-field fallback both preserve packed types.
assert(c:updateMany(c,function(r)
    if r.id==lo then return {reading=-0.0} end
    if r.id==0 then return {flag=true} end
end)==2)
assert(1/c:get(lo).reading==-math.huge and c:get(0).flag)
assert(c:updateMany(c,function(r)
    if r.id==lo then return {body="new\0body"} end
    if r.id==hi then return {group=-3,body="multi",note="created"} end
end)==2)
assert(c:get(lo).body=="new\0body" and c:get(hi).body=="multi" and c:get(hi).note=="created")
assert(c:where("group",-3):count()==1 and c:where("group",1):count()==2)
assert(c:updateMany(c,function(r) if r.id==0 then return {note="optional"} end end)==1)
assert(c:get(0).note=="optional")
assert(c:updateMany(c,function(r)
    if r.id==0 then return {note="revised!"} end
end)==1)
assert(c:get(0).note=="revised!")
assert(c:updateMany(c,function(r)
    if r.id==hi then r.note="returned"; return r end
end)==1)
assert(c:get(hi).note=="returned")
assert(c:updateMany(c,function(r) if r.id==hi then return {group=4} end end)==1)
assert(c:where("group",4):count()==1 and c:where("group",-3):count()==0)

-- A bad callback after a valid earlier write aborts the transaction.
rev=db.revision
local function reject(code,fn)
    local ok,err=pcall(c.updateMany,c,c,function(r)
        if r.id==lo then return {number=7} end
        return fn(r)
    end)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
    assert(db.revision==rev and c:get(lo).number==lo)
end
reject("PATCH",function() return false end)
reject("UNKNOWN_FIELD",function() return {unknown=7} end)
reject("INTEGER",function() return {number=1.5} end)
reject("IMMUTABLE_ID",function() return {id=42} end)
reject("READ_ONLY",function(r) c:update(r.id,{number=7}) end)
reject("ABORTED",function(r)
    local ok,err=pcall(c.update,c,r.id,{number=7})
    assert(not ok and tostring(err):find("PERSIST.READ_ONLY",1,true),tostring(err))
end)
reject("YIELD",function() coroutine.yield() end)
reject("CHANGE_LIMIT",function() return {number=7} end)
assert(c:get(0).number==hi and c:get(hi).number==0)

-- Multiple same-width edits and one size change share the original offsets.
-- Two resizes or an indexed field must also preserve all the other fields.
local m=declare(db,"multiple",{slot=2,indexes={"a","b"},fields={
    {"a","integer"},{"body","bytes"},{"b","integer"},{"n","integer"},
    {"tail","bytes"},{"flag","boolean"},{"extra","bytes","optional"}
}})
m:insert({id=1,a=7,body="x",b=2,n=8,tail="abc",flag=false})
local function change(patch)
    local calls=0
    assert(m:updateMany(m,function(r)
        calls=calls+1
        r.n,r.b=100,100
        return patch
    end)==1 and calls==1)
    local r=m:get(1)
    m:_verifyEntries(r)
    for k,v in pairs(patch) do assert(r[k]==v) end
    assert(r.a==7)
end
change({n=9,body="expanded\0data",flag=true,tail="cba"})
change({n=10,body="",tail="xyz",flag=false})
change({body="new",tail="longer",n=11})
change({n=12,b=3,flag=true})
change({n=13,extra="optional",body="changed"})
assert(m:where("b",3):count()==1 and m:where("b",2):count()==0)
assert(m:get(1).tail=="longer" and m:get(1).flag)
local ok,err=pcall(m.updateMany,m,m,function() return {body=string.rep("v",1750),n=20} end)
if provider=="tree" or provider=="mapped" or provider=="sqlite" then
    assert(not ok and tostring(err):find("PERSIST.VALUE_LIMIT",1,true),tostring(err))
    assert(m:get(1).n==13)
end

-- A mixed numeric/text scan checkpoints the actual last key of each chunk.
local a,b="a\0suffix","z"
for _,id in ipairs({a,b}) do
    c:insert({id=id,group=2,number=0,reading=0.0,flag=false,body="text"})
end
assert(c:updateMany(c,function(r)
    if r.id==hi or r.id==a then return {flag=true} end
end)==2)
assert(c:get(hi).flag and c:get(a).flag and not c:get(b).flag)
local function patch(r) return {body=r.body.."!"} end
if provider=="memory" then
    assert(c:updateMany(c:where("group",2),patch)==2)
    assert(c:get(a).body=="text!" and c:get(b).body=="text!")
else
    local originals={"new\0body","original","multi","text","text"}
    local mixed={lo,0,hi,a,b}
    local job=db:newJob()
    local function interruptAt(n)
        local ok,err=pcall(c.updateMany,c,c,patch,{job=job,chunkSize=2,onProgress=function(e)
            if e.completed==n and e.status=="running" then error("interrupt bulk test") end
        end})
        assert(not ok and tostring(err):find("interrupt bulk test",1,true),tostring(err))
        local status=db:jobStatus(job)
        assert(status.completed==n and status.examined==n)
        for i,id in ipairs(mixed) do
            assert(c:get(id).body==originals[i]..(i<=n and "!" or ""))
        end
        db:close()
        open()
        assert(db:pending()[1].id==job)
    end
    interruptAt(2)
    interruptAt(4)
    assert(c:updateMany(c,patch,{job=job,chunkSize=2})==5)
    assert(db:jobStatus(job).status=="completed" and #db:pending()==0)
    for i,id in ipairs(mixed) do assert(c:get(id).body==originals[i].."!") end
end
db:close()
print("PASS direct bulk patch, rollback and resume",provider)
