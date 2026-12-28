-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Trusted host experiment. The build embeds this file and a fixed SDK subset.
local path, key, live, seed, native = ...
local loaded = {lp_native=native}
function require(name)
    if not loaded[name] then loaded[name]=assert(modules[name],name)() end
    return loaded[name]
end
assert(not io and not os and not debug and not package and not load and not dofile)
local persist=require("persist")
local schema={slot=1,fields={{"visible","bytes"},{"hidden","bytes"}}}
local opts={provider="tree",layout="binary",compression="lz4",cachePages=32,
    encryption={keyRef=key}}
if seed then
    local db=persist.open(path,opts)
    local rows=declare(db,"items",schema)
    rows:insert({id=1,visible="unique-TEST-"..tostring(1234)..string.rep("x",128),hidden="excluded"})
    assert(db:syncAndClose())
    return
end
opts.security="private"
opts.privateCollections={items={schema=schema,fields={"visible"}}}
opts.policy={
    authority=function() return "profile-42" end,
    valid=function(_,token,phase) return token==42 and live(phase) end,
    authorize=function(_,r)
        return r.collection=="items" and (r.operation=="collection" or
            (r.id==1 and (r.operation=="point" or
              (r.operation=="project" and #r.fields==1 and r.fields[1]=="visible"))))
    end,
}
local owner=persist.open(path,opts)
local function read(db)
    local row=declare(db,"items"):get(1)
    return row and row.hidden==nil and #row.visible==144
end
return function()
    local ok,result=owner:request(42,read)
    return ok and result==true
end, function()
    local ok,s=owner:retire()
    return ok,s.closed,s.checked,s.flags,s.reconcile
end
