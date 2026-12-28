-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- The destination is always private. No handset selector or live profile.
local p,lab=require("persist"),require("lab")
local path,phase=arg[1],arg[2]
local function open(file,n,legacy)
    local d=p.open(file,{provider="tree",compression="lz4",layout="binary",legacySource=legacy,
        encryption={keyRef=lab.issue(n)}})
    local c=declare(d,"items",{slot=1,indexes={"rank"},fields={{"rank","integer"},{"text","bytes"}}})
    return d,c
end
local a=open(path,1,true)
local b,c=open(path..".new",2)
local copy=require("persist.upgrade")
local function step(links)
    return copy(a,b,{"items"},"bound-test-generation",25,links or function(_,row) return row.id==row.rank end)
end
if phase=="before" then assert(c:count()==0)
elseif phase=="after" then assert(c:count()==25)
elseif phase=="start" then step() error("expected fail-stop")
elseif phase=="verify" then
    assert(c:count()==100)
    local r=b.revision
    assert(not pcall(step,function() return false end))
    local done,total=step()
    assert(done and total==100 and b.revision==r and c:count()==100)
    print("PASS reopened verification, failed links rejected, no additional publication")
else error("unexpected phase") end
if phase~="verify" then
    for i=1,5 do
        local done,total=step()
        if done then assert(total==100) break end
        assert(i<5)
    end
end
if arg[3] then
    local mask=tonumber(arg[3])
    local ok,bits=b:syncAndClose()
    assert(ok==(mask==0) and bits==mask and b.closed)
    assert(not a:capabilities().syncAndClose and not pcall(a.syncAndClose,a))
    if not ok then print("PASS publication withheld",bits) end
else b:close() end
a:close()
print("PASS",phase)
