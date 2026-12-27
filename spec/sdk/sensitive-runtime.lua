local path, key, native, authorize, phase = ...
local loaded = {lp_native=native}
function require(name)
    if not loaded[name] then loaded[name]=assert(modules[name],name)() end
    return loaded[name]
end
local persist=require("persist")
local schema={slot=1,fields={{"visible","bytes"},{"hidden","bytes"}}}
local opts={
    provider="tree",layout="binary",compression="lz4",cachePages=32,encryption={keyRef=key},
}
if phase=="seed" then
    local impossible={security="sensitive",encryption={keyRef=key}}
    local accepted,reason=persist.tryOpen(path,impossible)
    assert(not accepted and reason.code=="SECURITY_UNAVAILABLE")
    local db=persist.open(path,opts)
    local rows=db:collection("items",schema)
    rows:insert({id=1,visible="sensitive-probe-"..tostring(12345),hidden="excluded"})
    assert(db:syncAndClose())
    return
end
if phase=="verify_committed" then
    local db=persist.open(path,opts)
    assert(db:collection("items",schema):get(1).visible=="sensitive-probe-54321")
    assert(db:syncAndClose())
    return
end
if phase=="verify_original" then
    local db=persist.open(path,opts)
    assert(db:collection("items",schema):get(1).visible=="sensitive-probe-12345")
    assert(db:syncAndClose())
    return
end
assert(not io and not os and not debug and not package and not load and not dofile)
assert(not loadfile and not collectgarbage and not print and not warn)
assert(not rawget(_G,"outside_session"))
opts.security="sensitive"
opts.privateCollections={items={schema=schema,fields={"visible"},writes={update={"visible"}}}}
opts.policy={
    authority=function() return "fixture-profile" end,
    valid=function(_,token,where) return token==42 and authorize(where) end,
    authorize=function(_,request)
        return request.collection=="items" and (request.operation=="collection" or
            (request.id==1 and (request.operation=="point" or request.operation=="write" or
              request.operation=="before" or request.operation=="writeIndex" or
              (request.operation=="project" and #request.fields==1 and request.fields[1]=="visible"))))
    end,
}
local owner=persist.open(path,opts)
assert(owner:capabilities().securityProfile=="sensitive")
assert(owner:capabilities().gcMode==native.sensitiveGC())
if phase=="oom" then
    -- Exhaust after creating the real owner but before presenting it to C.
    assert(#string.rep("allocate",1024*1024)>0)
end
return owner, function(db,operation,arg)
    assert(operation==8 or operation==9 or operation==10 or operation==11)
    assert(arg==1)
    local collection=db:collection("items")
    local row,revision=collection:getWithRevision(arg)
    assert(row.hidden==nil and row.visible)
    if operation==9 then return row end
    if operation==10 then
        assert(#string.rep("allocate",1024*1024)>0)
    end
    if operation==11 then
        local replacement=row.visible=="sensitive-probe-12345" and "sensitive-probe-54321" or "sensitive-probe-12345"
        assert(collection:updateIf(arg,{visible=replacement},revision))
        return replacement
    end
    return row.visible
end
