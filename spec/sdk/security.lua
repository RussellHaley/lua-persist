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
for _,profile in ipairs({"private","sensitive","secret"}) do
    rejected(profile,"SECURITY_UNAVAILABLE")
end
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
function guard:valid(token) return token=="authorized" and self.epoch=="active" end
function guard:authorize(request)
    if request.operation=="project" then
        assert(math.type(request.id)=="integer")
        if self.mutableIDs then self.mutableIDs[2]=2 end
        if self.hideProjection and request.id==2 then return false end
        return request.fields[1]=="visible" and #request.fields==1
    end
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

if arg[2]=="lab" then
    local lab=require("lab")
    local own=configuration(lab.issue(1))
    local path=assert(arg[1])
    -- A trusted seeding owner populates the store. The request façade is read-only.
    local seed=persist.open(path,{provider="tree",layout="binary",compression="lz4",encryption=own.encryption})
    local rows=seed:collection("items",own.privateCollections.items.schema)
    rows:insert({id=1,visible="first",secret="hidden one"})
    rows:insert({id=2,visible="second",secret="hidden two"})
    assert(seed:syncAndClose())

    local owner=persist.open(path,own)
    local capabilities=owner:capabilities()
    assert(capabilities.securityProfile=="private" and capabilities.policy.projection=="allowlisted")
    assert(not capabilities.policy.mutation and not capabilities.policy.subscription)
    own.privateCollections.items.fields[1]="secret"
    own.privateCollections.items.schema.slot=2

    local escaped
    local ok,result=owner:request("authorized",function(db)
        assert(db.transaction==nil and db.dispatch==nil and db.retire==nil)
        local c=db:collection("items")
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
