-- Disposable encrypted RAM32 LPS3 database. The edit phase can run with
-- either native publication crash hook after a separate prepare phase.
local persist=require("persist")
local path,key,phase=assert(arg[1]),assert(arg[2]),assert(arg[3])
local opts={provider="tree",layout="binary",compression="lz4",cachePages=32,
    encryption={keyFile=key},dirtyPages=32}
local db=persist.open(path,opts)
local limits=db:capabilities().limits
assert(limits.spillSupported and limits.spillEnabled and limits.dirtyPages==32)
local n,groups=10000,64

local function verify(c,shift)
    assert(c:each(function(r,id)
        assert(r.stamp==id+shift and r.grp==id%groups)
    end)==n)
    for group=0,groups-1 do
        local row=c:where("grp",group):orderByDescending("stamp"):take(1):requireIndex():first()
        local id=n-(n+groups-group)%groups
        assert(row.id==id and row.stamp==id+shift)
    end
end

if phase=="prepare" then
    local c=db:create("items",{slot=1,indexes={{name="by_group",fields={"grp","stamp"},compact=true}},
        fields={{"grp","integer"},{"stamp","integer"},{"body","bytes"}}})
    assert(c:insertMany(n,function(i,r)
        r.id,r.grp,r.stamp,r.body=i,i%groups,i,("%08d-message"):format(i)
    end)==n)
    verify(c,0)
else
    local c=db:collection("items")
    local function rekey()
        assert(c:updateMany(c,function(r) return {stamp=r.stamp+n} end)==n)
        local m=db.env:metrics()
        assert(m.bufferedSpills>0 and m.bufferedReads>0 and m.elidedSpills>0)
        assert(m.peakPages<=32 and m.nativePeak<=384*1024)
        assert(c:get(n//2).stamp==n+n//2)
    end
    if phase=="rollback" then
        local ok,err=pcall(db.transaction,db,function()
            rekey()
            error("intentional spill rollback")
        end)
        assert(not ok and tostring(err):find("intentional spill rollback",1,true))
        db:cacheLimit(32,true)
        verify(c,0)
    elseif phase=="edit" then
        db:transaction(rekey)
    else
        assert(phase=="original" or phase=="published")
        verify(c,phase=="original" and 0 or n)
    end
end
assert(db:syncAndClose())
print("PASS RAM32 buffered spill "..phase)
