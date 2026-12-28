-- Disposable encrypted RAM32 store, synthetic records and revocable test keys.
local persist,lab,native=require("persist"),require("lab"),require("lp_native")
local path=assert(arg[1])
local schema={slot=1,indexes={"group"},fields={
    {"group","integer"},{"value","integer"},{"body","bytes"}}}
local marker="unique-TEST-1234"
local function options(policy)
    return {security="standard",provider="tree",layout="binary",compression="lz4",
        encryption={keyRef=lab.issue(1)},policy=policy}
end
local function open(name)
    local db=persist.open(name,options())
    assert(db:capabilities().securityProfile=="standard")
    local ok,c=pcall(db.collection,db,"items")
    if not ok then
        assert(tostring(c):find("PERSIST.UNKNOWN_COLLECTION",1,true),tostring(c))
        c=db:create("items",schema)
    end
    return db,c
end
local function fill(i,r)
    r.id,r.group,r.value,r.body=i,i%7,0,marker..i
end
local function verify(c,n,changed)
    local count=0
    c:each(function(r)
        count=count+1
        assert(r.id==count and r.group==r.id%7 and r.body==marker..r.id)
        assert(r.value==(r.id<=changed and 1 or 0))
    end)
    assert(count==n)
end
local function rejected(code,fn)
    local ok,err=pcall(fn)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
local function releaseDenied(db)
    assert(native.marker(0)+native.marker(1)==0)
    rejected("DENIED",function() db:collection("items"):get(1) end)
    db:close()
    assert(native.empty())
    lab.lock(false)
end

-- Policy-owned Standard preserves its original, checked insertMany overload.
-- No callback-based update, job access or direct writer crosses the proxy.
local guard={deny=false}
function guard:authority() return "grant" end
function guard:valid(token) return token==42 end
function guard:authorize(r)
    if r.operation=="write" and r.phase=="actual" then
        self.checks=self.checks+1
        if r.id==self.deny then return false end
    end
    return true
end
local function noJobs(db)
    for _,method in ipairs({"newJob","pending","jobStatus","abandon","writer","env"}) do
        assert(db[method]==nil,method)
    end
end
local function denied(owner,token,fn)
    local ok,err=owner:request(token,fn)
    assert(not ok and err.code=="DENIED" and not err.stats)
    for _,v in pairs(err) do
        assert(type(v)~="string" or not v:find(marker,1,true))
    end
    return err
end
local protected=path..".policy"
local seed=open(protected)
local reserved=seed:newJob()
assert(seed:syncAndClose())
local owner=persist.open(protected,options(guard))
noJobs(owner)
local invoked=0
local function unexpected() invoked=invoked+1 end
denied(owner,10,unexpected)
local function checkProxy(c)
    assert(c.updateMany==nil and not c.db and not c._stage)
    assert(c:where("group",1).updateMany==nil)
end
assert(owner:request(42,function(db)
    noJobs(db)
    checkProxy(db:collection("items"))
    db:transaction(function(tx) checkProxy(tx.items) end)
end))
for _,opts in ipairs({{}, {job=true,onProgress=unexpected,onError=unexpected},
        {job=reserved,onProgress=unexpected,onError=unexpected}}) do
    denied(owner,42,function(db)
        db:collection("items"):insertMany(1,unexpected,opts)
    end)
end
assert(invoked==0)
guard.checks,guard.deny=0,3
local reason=denied(owner,42,function(db)
    db:collection("items"):insertMany(4,fill)
end)
assert(reason.certainty=="aborted" and guard.checks==3)
guard.checks,guard.deny=0,false
assert(owner:request(42,function(db)
    local c=db:collection("items")
    assert(c:count()==0)
    assert(c:insertMany(4,fill)==4)
end))
assert(guard.checks==4)
assert(owner:retire())
denied(owner,42,unexpected)
assert(invoked==0)
local db,c=open(protected)
verify(c,4,0)
assert(#db:pending()==1 and db:jobStatus(reserved).status=="reserved" and db:syncAndClose())
print("PASS policy grant, per-row checks, rollback and restricted methods")

-- Cross the former 256-row boundary and revoke the key with a dirty leaf
-- already staged. Both patch and scan-only continuations must stop immediately.
db,c=open(path)
local n=300
assert(c:insertMany(n,fill)==n)
local rev=db.revision
for _,skip in ipairs({false,true}) do
    local seen,reported=0,nil
    rejected("DENIED",function()
        c:updateMany(c,function(r)
            seen=seen+1
            if r.id==137 then
                assert(native.marker(0)+native.marker(1)>0)
                lab.lock(true)
                if skip then return nil end
            end
            return {value=r.value+1}
        end,{onError=function(e) reported=e end})
    end)
    assert(seen==137 and reported and reported.code=="DENIED" and
        reported.certainty=="aborted" and reported.completed==0)
    releaseDenied(db)
    db,c=open(path)
    assert(db.revision==rev)
    verify(c,n,0)
end
print("PASS encrypted atomic revocation before overwrite and before next read")

-- Reserve and interrupt an update. Only the first checkpoint can be visible.
local id=db:newJob()
local calls,fail=0,nil
local function update(r)
    calls=calls+1
    if r.id==43 then lab.lock(true) end
    return {value=r.value+1}
end
rejected("DENIED",function()
    c:updateMany(c,update,{job=id,chunkSize=40,source="input-v1",onError=function(e) fail=e end})
end)
assert(calls==43 and fail and fail.code=="DENIED" and fail.id==id)
releaseDenied(db)
db,c=open(path)
verify(c,n,40)
local pending=db:pending()
assert(#pending==1 and pending[1].id==id and pending[1].completed==40 and pending[1].examined==40)
rejected("JOB_MISMATCH",function()
    c:updateMany(c,unexpected,{job=id,source="other-input"})
end)
assert(invoked==0 and db:jobStatus(id).completed==40)
assert(db:syncAndClose())
local other,d=open(path..".other")
rejected("JOB_MISSING",function() d:updateMany(d,unexpected,{job=id,source="input-v1"}) end)
assert(invoked==0 and #other:pending()==0 and other:syncAndClose())
db,c=open(path)
assert(c:updateMany(c,function(r) return {value=r.value+1} end,{job=id,source="input-v1"})==n)
assert(#db:pending()==0 and db:jobStatus(id).status=="completed")
assert(db:syncAndClose())
db,c=open(path)
verify(c,n,n)
assert(db:syncAndClose() and native.empty())
print("PASS encrypted resume, job binding and exactly-once final values")

-- Automatic insert jobs also stop at the last authorized checkpoint.
db,c=open(path..".import")
local events,imports={},0
rejected("DENIED",function()
    c:insertMany(60,function(i,r)
        imports=imports+1
        fill(i,r)
        if i==27 then lab.lock(true) end
    end,{job=true,chunkSize=25,onProgress=function(e) events[#events+1]=e end})
end)
assert(imports==27 and #events==2)
local auto=events[1].id
assert(events[1].status=="started" and events[1].completed==0)
assert(events[2].status=="running" and events[2].completed==25 and events[2].id==auto)
releaseDenied(db)
db,c=open(path..".import")
assert(auto and db:jobStatus(auto).completed==25)
verify(c,25,0)
assert(c:insertMany(60,fill,{job=auto,chunkSize=25})==60)
verify(c,60,0)
assert(db:syncAndClose() and native.empty())
for _,name in ipairs({path,protected,path..".import"}) do
    local file=assert(io.open(name,"rb"))
    local image=assert(file:read("a"))
    assert(file:close())
    assert(#image>0 and not image:find(marker,1,true))
end
print("PASS encrypted Standard bulk and policy matrix")
