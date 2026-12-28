local persist=require("persist")
local opens=0
local provider={open=function()
    opens=opens+1
    return require("persist.providers.memory").open()
end}

local function rejected(profile,code)
    local ok,err=persist.tryOpen(nil,{provider=provider,security=profile})
    assert(not ok and err.code==code and err.phase=="open")
    assert(opens==0)
end
for _,profile in ipairs({"private","sensitive"}) do
    rejected(profile,"SECURITY_UNAVAILABLE")
end
rejected("secret","SECURITY_PROFILE")
local supported,why=persist.tryOpen(nil,{security="secret"})
assert(not supported and why.code=="SECURITY_UNAVAILABLE")
assert(opens==0)
for _,profile in ipairs({"unknown","",false,42,{}}) do
    rejected(profile,"SECURITY_PROFILE")
end
for _,profile in ipairs({false,"standard"}) do
    local opts={provider=provider}
    if profile then opts.security=profile end
    local db=persist.open(nil,opts)
    assert(db:capabilities().securityProfile=="standard")
    local items=db:collection("items")
    items:insert({id=1,value="example"})
    assert(items:get(1).value=="example")
    db:close()
end
assert(opens==2)
print("PASS security profile admission and standard compatibility")

local guard={epoch="active"}
function guard:authority() return self.epoch end
function guard:valid(token,phase)
    if phase=="delivery" and self.delivery then self.delivery() end
    return token=="authorized" and self.epoch=="active"
end
function guard:authorize(request)
    if request.operation=="project" then
        assert(math.type(request.id)=="integer")
        if self.mutableIDs then self.mutableIDs[2]=2 end
        if self.hideProjection and request.id==2 then return false end
        return request.fields[1]=="visible" and #request.fields==1
    end
    if request.operation=="write" and self.denyWrites then return false end
    return request.id~=2 or not self.hideSecond
end

local function configuration(ref)
    return {security="private",provider="tree",layout="binary",
        compression="lz4",encryption={keyRef=ref},policy=guard,
        privateCollections={items={schema={slot=1,fields={{"visible","bytes"},{"secret","bytes"}}},
            fields={"visible"}}}}
end
local function unavailable(opts,code)
    local ok,err=persist.tryOpen(nil,opts)
    assert(not ok and err.code==code and err.phase=="open",tostring(err and err.code))
end
local options=configuration(io.stdout)
options.encryption={keyFile="not-opened"}
unavailable(options,"SECURITY_UNAVAILABLE")
options=configuration(io.stdout)
options.policy={}
unavailable(options,"SECURITY_UNAVAILABLE")
options=configuration(io.stdout)
options.journal=true
unavailable(options,"SECURITY_UNAVAILABLE")
options=configuration(io.stdout)
options.privateCollections.items.fields={"visible","visible"}
unavailable(options,"SECURITY_PROFILE")
options=configuration(io.stdout)
options.privateCollections={}
unavailable(options,"SECURITY_PROFILE")
options=configuration(io.stdout)
options.security="sensitive"
unavailable(options,"SECURITY_UNAVAILABLE")

if arg[2]=="lab" then
    local lab=require("lab")
    local own=configuration(lab.issue(1))
    local path=assert(arg[1])
    local function noJobs(db)
        for _,method in ipairs({"newJob","pending","jobStatus","abandon"}) do
            assert(db[method]==nil,method.." exposed on Private façade")
        end
    end

    local function noBulk(db,c)
        noJobs(db)
        assert(db.reaction==nil and db.dispatch==nil)
        for _,method in ipairs({"insertMany","updateMany","stream"}) do
            assert(c[method]==nil,method.." exposed on Private collection")
        end
        local callbacks=0
        local function fill(_,row)
            callbacks=callbacks+1
            row.id,row.visible=99,"unexpected"
        end
        local function patch()
            callbacks=callbacks+1
            return {visible="unexpected"}
        end
        assert(not pcall(function() c:insertMany(1,fill) end))
        assert(not pcall(function() c:insertMany(1,fill,{job=true,source="private-lab"}) end))
        assert(not pcall(function() c:updateMany(c,patch) end))
        assert(not pcall(function() c:updateMany(c,patch,{job=true,source="private-lab"}) end))
        assert(callbacks==0)
    end

    local function unchangedJob(db,id)
        local pending=db:pending()
        assert(#pending==1 and pending[1].id==id)
        local status=db:jobStatus(id)
        assert(status.status=="reserved" and status.completed==0 and status.examined==0)
    end

    -- A trusted seeding owner populates the store. The request façade is read-only.
    local readOnlyOptions={provider="tree",layout="binary",compression="lz4",encryption=own.encryption}
    local seed=persist.open(path,readOnlyOptions)
    local readOnlySchema=configuration(own.encryption.keyRef).privateCollections.items.schema
    local rows=seed:collection("items",readOnlySchema)
    rows:insert({id=1,visible="first",secret="hidden one"})
    rows:insert({id=2,visible="second",secret="hidden two"})
    local readOnlyJob=seed:newJob()
    assert(seed:syncAndClose())

    local owner=persist.open(path,own)
    noJobs(owner)
    local capabilities=owner:capabilities()
    assert(capabilities.securityProfile=="private" and capabilities.policy.projection=="allowlisted")
    assert(not capabilities.policy.mutation and not capabilities.policy.subscription)
    own.privateCollections.items.fields[1]="secret"
    own.privateCollections.items.schema.slot=2

    local escaped
    local ok,result=owner:request("authorized",function(db)
        assert(db.transaction==nil and db.dispatch==nil and db.retire==nil)
        local c=db:collection("items")
        noBulk(db,c)
        escaped=c
        assert(c.select==nil and c.toTable==nil and c.subscribe==nil and c.insert==nil)
        assert(c.edit==nil and c.preflight==nil and c.delete==nil)
        local point=c:get(1)
        assert(point.visible=="first" and point.secret==nil and point.id==nil)
        assert(c:get(99)==nil)
        local row,revision=c:getWithRevision(2)
        assert(row.visible=="second" and row.secret==nil and math.type(revision)=="integer")
        assert(c:getWithRevision(99)==nil)
        local entries=c:getMany({2,99,1,2})
        assert(#entries==4 and entries[1].id==2 and entries[1].value.visible=="second")
        assert(entries[2].id==99 and not entries[2].found and entries[2].value==nil)
        assert(entries[3].id==1 and entries[3].value.visible=="first")
        assert(entries[4].id==2 and entries[4].value.visible=="second")
        assert(entries[1].value~=entries[4].value and entries[1].value.secret==nil)
        entries[1].value.visible="changed"
        assert(entries[4].value.visible=="second")
        return point
    end)
    assert(ok and result.visible=="first")
    assert(not pcall(escaped.get,escaped,1))
    local function refused(fn)
        local accepted,err=owner:request("authorized",fn)
        assert(not accepted and err.code=="DENIED")
    end
    refused(function(db) return db:collection("missing") end)
    refused(function(db) return db:collection("items",{slot=2}) end)
    refused(function(db) return db:collection("items"):getMany({1},{stats=true}) end)
    guard.hideProjection=true
    refused(function(db) return db:collection("items"):get(2) end)
    refused(function(db) return db:collection("items"):getMany({1,2}) end)
    local ids={1,99}
    guard.mutableIDs=ids
    ok,result=owner:request("authorized",function(db) return db:collection("items"):getMany(ids) end)
    guard.mutableIDs=nil
    assert(ok and result[1].found and result[2].id==99 and not result[2].found and ids[2]==2)
    guard.hideProjection=false
    guard.hideSecond=true
    refused(function(db) return db:collection("items"):getMany({1,2}) end)
    local accepted,err=owner:request("invalid",function() error("admitted invalid token") end)
    assert(not accepted and err.code=="DENIED")
    assert(owner:retire())
    guard.hideSecond=false
    seed=persist.open(path,readOnlyOptions)
    rows=seed:collection("items",readOnlySchema)
    assert(rows:get(1).visible=="first" and rows:get(1).secret=="hidden one")
    assert(rows:get(2).visible=="second" and rows:get(2).secret=="hidden two")
    assert(rows:count()==2)
    unchangedJob(seed,readOnlyJob)
    assert(seed:syncAndClose())

    local ordered=configuration(lab.issue(1))
    local entry=ordered.privateCollections.items
    entry.schema={slot=1,indexes={"visible"},
        fields={{"visible","bytes"},{"secret","bytes","optional"}}}
    entry.order={"visible"}
    entry.writes={insert={"visible"},update={"visible"},delete=true}
    local indexPath=path..".ordered"
    local standard={provider="tree",layout="binary",compression="lz4",encryption=ordered.encryption}
    seed=persist.open(indexPath,standard)
    rows=seed:collection("items",entry.schema)
    rows:insert({id=1,visible="c",secret="keep"})
    rows:insert({id=2,visible="a",secret="hidden"})
    local writableJob=seed:newJob()
    assert(seed:syncAndClose())
    owner=persist.open(indexPath,ordered)
    noJobs(owner)
    local function request(fn)
        return owner:request("authorized",function(db) return fn(db:collection("items")) end)
    end
    local function reject(code,fn)
        local allowed,reason=request(fn)
        assert(not allowed and reason.code==code,tostring(reason and reason.code))
    end
    ok,result=owner:request("authorized",function(db)
        local c=db:collection("items")
        noBulk(db,c)
        local first=c:ordered("visible",2)
        assert(#first==2 and first[1].visible=="a" and first[2].visible=="c")
        assert(first[1].id==nil and first[1].secret==nil)
        local reverse=c:ordered("visible",1,true)
        assert(#reverse==1 and reverse[1].visible=="c")
        local _,revision=c:getWithRevision(1)
        return revision
    end)
    assert(ok and math.type(result)=="integer")
    local firstRevision=result
    reject("BUDGET",function(c) return c:ordered("visible",129) end)
    reject("DENIED",function(c) return c:ordered("secret",2) end)
    guard.hideSecond=true
    reject("DENIED",function(c) return c:ordered("visible",2) end)
    guard.hideSecond=false
    reject("DENIED",function(c) return c:insert({id=3,visible="b",secret="disallowed"}) end)
    ok,result=request(function(c) return c:insert({id=3,visible="b"}) end)
    assert(ok and result==true)
    guard.denyWrites=true
    reject("DENIED",function(c) return c:updateIf(1,{visible="discarded"},firstRevision) end)
    guard.denyWrites=false
    ok,result=request(function(c) return c:updateIf(1,{visible="d"},firstRevision) end)
    assert(ok and result==true)
    reject("CONFLICT",function(c) return c:updateIf(1,{visible="stale"},firstRevision) end)
    ok,result=request(function(c) local _,revision=c:getWithRevision(3) return revision end)
    assert(ok and math.type(result)=="integer")
    local insertedRevision=result
    ok,result=request(function(c) return c:deleteIf(3,insertedRevision) end)
    assert(ok and result==true)

    ok,result=request(function(c) local _,revision=c:getWithRevision(1) return revision end)
    assert(ok and math.type(result)=="integer")
    local deliveredRevision=result
    guard.delivery=function()
        guard.delivery=nil
        local pending,reason=owner:retire()
        assert(not pending and reason.code=="BUSY")
    end
    ok,result=request(function(c) return c:updateIf(1,{visible="committed"},deliveredRevision) end)
    assert(not ok and result.code=="DENIED" and result.certainty=="committed" and result.reconcile)
    local retired,status=owner:retire()
    assert(not retired and status.closed and status.reconcile)
    local retryOK,retry=owner:retire()
    assert(not retryOK and retry.closed and retry.reconcile)

    seed=persist.open(indexPath,standard)
    rows=seed:collection("items",entry.schema)
    assert(rows:get(1).visible=="committed" and rows:get(1).secret=="keep" and not rows:get(3))
    assert(rows:get(2).visible=="a" and rows:get(2).secret=="hidden")
    assert(rows:count()==2)
    unchangedJob(seed,writableJob)
    assert(seed:syncAndClose())
    print("PASS encrypted Private ordered projection and conditional writes")

    local classic=configuration(lab.issue(1))
    classic.layout="classic"
    classic.privateCollections={structured={schema={},fields={"visible"}}}
    seed=persist.open(path..".classic",{provider="tree",compression="lz4",encryption=classic.encryption})
    seed:collection("structured"):insert({id=1,visible={field="nested private value"}})
    assert(seed:syncAndClose())
    owner=persist.open(path..".classic",classic)
    refused(function(db) return db:collection("structured"):get(1) end)
    refused(function(db) return db:collection("structured"):getMany({99,1}) end)
    lab.revoke(1)
    guard.epoch="retired"
    local _,status=owner:retire()
    assert(status.closed)
    local native=require("lp_native")
    assert(native.empty())
    refused(function() error("admitted retired owner") end)
    print("PASS encrypted Private point projection and trusted retirement")
end
