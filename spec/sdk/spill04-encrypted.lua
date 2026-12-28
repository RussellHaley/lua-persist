-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Encrypted LPS3 dirty-page spill qualification. Caller supplies a disposable
-- store path and an existing key file through arg[1] and arg[2].
package.path="./?.lua;./?/init.lua;"..package.path
local persist=require("persist")
local path,key=assert(arg[1]),assert(arg[2])
local opts={provider="tree",layout="binary",compression="lz4",
    encryption={keyFile=key},dirtyPages=32}
local schema={slot=1,indexes={"group"},fields={
    {"group","integer"},{"version","integer"},{"body","bytes"}}}
local n=2400

-- Generate each payload on demand. The bytes resist compression so that the
-- transaction exercises many LPS3 frames without keeping a Lua copy of the data.
local function body(id,version)
    local x=(id*2654435761+version*2246822519)&0xffffffff
    local bytes={}
    for i=1,704 do
        x=(x~(x<<13))&0xffffffff
        x=(x~(x>>17))&0xffffffff
        x=(x~(x<<5))&0xffffffff
        bytes[i]=string.char(x&255)
    end
    return table.concat(bytes)
end
local function open()
    local db=persist.open(path,opts)
    return db,declare(db,"spill",schema)
end
local function close(db)
    assert(#db.errors==0)
    assert(db:syncAndClose())
end
local function verify(c,version)
    local count=0
    c:each(function(r)
        assert(r.id>=1 and r.id<=n and r.group==r.id%19)
        assert(r.version==version and r.body==body(r.id,version))
        count=count+1
    end)
    assert(count==n)
end
local function patch(version)
    return function(r)
        return {version=version,body=body(r.id,version)}
    end
end

local db,c=open()
assert(c:insertMany(n,function(i,r)
    r.id,r.group,r.version,r.body=i,i%19,0,body(i,0)
end)==n)
verify(c,0)
close(db)

db,c=open()
verify(c,0)
local revision=db.revision
-- Both passes revisit rows and frames staged by the same transaction.
local ok,err=pcall(db.transaction,db,function()
    assert(c:updateMany(c,patch(1))==n)
    assert(c:updateMany(c,patch(2))==n)
    assert(c:get(n//2).body==body(n//2,2))
    error("rollback after encrypted spill")
end)
assert(not ok and tostring(err):find("rollback after encrypted spill",1,true))
assert(db.revision==revision)
verify(c,0)
close(db)

db,c=open()
verify(c,0)
db:transaction(function()
    assert(c:updateMany(c,patch(1))==n)
    assert(c:updateMany(c,patch(2))==n)
end)
verify(c,2)
close(db)

db,c=open()
verify(c,2)
assert(c:where("group",7):count()==n//19+((n%19>=7) and 1 or 0))
close(db)
print("PASS encrypted LPS3 spill, repeated updates, rollback and reopen")
