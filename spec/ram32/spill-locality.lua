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
    if phase=="batch" then
        -- Exercise the private writer outside an explicit transaction.
        -- A callback may inspect earlier rows through the index. Its own
        -- error must discard any outstanding run, including a partial one.
        local revision=db.revision
        local function checkPair(id,shift)
            local r=c:where("grp",id%groups):where("stamp",id+shift)
                :requireIndex():requireBounded(2):first()
            assert(r.id==id and r.stamp==id+shift)
        end
        local ok,err=pcall(c.updateMany,c,c,function(r)
            if r.id==6901 then checkPair(6900,n) end
            if r.id==8983 then error("stop with pending keys") end
            return {stamp=r.stamp+n}
        end)
        assert(not ok and tostring(err):find("stop with pending keys",1,true),tostring(err))
        assert(db.revision==revision)
        verify(c,0)
        assert(c:updateMany(c,function(r)
            if r.id==7601 then checkPair(7600,n) end
            return {stamp=r.stamp+n}
        end)==n)
        verify(c,n)
        local count=0
        assert(c:insertMany(n,function(i,r)
            if i==7121 then checkPair(n+i-1,n) end
            count=count+1
            r.id,r.grp,r.stamp,r.body=n+i,(n+i)%groups,2*n+i,"new"
        end)==n)
        assert(count==n)
        assert(db:syncAndClose())
        db=persist.open(path,opts)
        c=db:collection("items")
        for i=1,groups do checkPair(2*n+1-i,n) end
        assert(db.revision==revision+2 and c:count()==2*n)
    elseif phase=="rollback" then
        local ok,err=pcall(db.transaction,db,function()
            rekey()
            error("intentional spill rollback")
        end)
        assert(not ok and tostring(err):find("intentional spill rollback",1,true))
        db:cacheLimit(32,true)
        verify(c,0)
    elseif phase=="edit" then
        db:transaction(rekey)
        local m=db.env:metrics()
        assert(m.syncs==2 and m.metadataWrites>0)
        -- This single-region workload shares extent slots and cancels
        -- allocations retired before they reach the staged map.
        assert(m.metadataWrites<=4+m.bufferedSpills//40,
            ("metadata writes %d for %d buffered spills"):format(m.metadataWrites,m.bufferedSpills))
    else
        assert(phase=="original" or phase=="published")
        verify(c,phase=="original" and 0 or n)
    end
end
assert(db:syncAndClose())
print("PASS RAM32 buffered spill "..phase)
