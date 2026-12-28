-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local lab=require("lab")
local p=require("persist")
local path,phase=arg[1].."/",arg[2]
local function opts(ref)
    return {provider="tree",layout="binary",cachePages=64,compression="lz4",encryption={keyRef=ref}}
end
local function open(n,ref)
    local d=p.open(path..n,opts(ref or lab.issue(n)))
    return d,declare(d,"messages",{slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}})
end
local text=("private_body"):rep(20)
local function seed()
    local d,c=open(1)
    for j=0,39 do c:insertMany(10,function(i,r) r.id=j*10+i r.stamp=r.id r.body=text end) end
    d:close()
end
local function bad(ref,category)
    local ok,e=p.tryOpen(path.."1",opts(ref))
    assert(not ok and e.category==category,e.category)
end
if phase=="checks" then
    seed()
    bad(lab.issue(1,99),"denied")
    bad(lab.issue(1,7,0),"denied")
    bad(lab.issue(3),"authentication")
    bad(io.stdout,"denied")
    assert(not p.tryOpen(path.."1",{provider="tree",compression="lz4"}))
    local old=lab.issue(1)
    local d,c=open(1,old)
    for i=1,1000 do assert(c:get((i*43)%400+1).body==text) end
    assert(d:cacheStats().cachePages>16)
    lab.lock(true)
    bad(old,"denied")
    local ok,e=d:attempt(function() return c:get(1) end)
    assert(not ok and e.category=="denied" and d:cacheStats().cachePages==16)
    assert(not pcall(d.dispatch,d))
    lab.lock(false)
    assert(not pcall(c.get,c,1))
    d:close()
    bad(old,"denied")
    d,c=open(1)
    ok,e=d:attempt(function() d:transaction(function()
        c:update(1,{body="should abort"})
        lab.lock(true)
    end) end)
    assert(not ok and e.certainty=="aborted" and e.category=="denied",e.category)
    d:close()
    lab.lock(false)
    d,c=open(1)
    assert(c:get(1).body==text)
    lab.revoke(1)
    assert(not pcall(c.get,c,1))
    bad(lab.issue(1),"denied")
    d:close()
    print("PASS opaque device/profile/epoch, auth, purge, lock, stale handles, abort, revoke")
    return
end
local function stop(at) if phase==at then os.exit(83,false) end end
if phase=="create" then seed() lab.mark(path,1) return end
if phase=="old" or phase=="new" then
    local active=lab.active(path)
    assert(active==(phase=="old" and 1 or 2))
    if active==2 then lab.revoke(1) end
    local d,c=open(active)
    assert(c:count()==400)
    for i=1,400 do assert(c:get(i).body==text) end
    d:close()
    return
end
assert(lab.active(path)==1)
local a=open(1)
local b=open(2)
local copy=require("persist.generation")
repeat
    local done,n=copy(a,b,{"messages"},"7/42/1/2",20,function() return true end)
    if not done then stop("batch") else assert(n==400) end
until done
a:close() b:close()
stop("verified")
lab.mark(path,2,phase)
lab.revoke(1)
stop("retired")
