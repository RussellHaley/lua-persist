-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local persist=require("persist")
local path,key,wrong=arg[1],arg[2],arg[3]
local function options(keyFile)
    return {provider="tree",layout="binary",compression="lz4",encryption={keyFile=keyFile}}
end
local schema={slot=1,fields={{"body","bytes"}}}
local body=("read-before-decode"):rep(50)
local function read(db)
    local c=declare(db,"samples",schema)
    for _=1,3 do
        db:cacheLimit(32,true)
        assert(c:get(1).body==body)
    end
    assert(db:syncAndClose())
end
local function rejects(candidate)
    local ok,err=persist.tryOpen(path,options(candidate))
    assert(not ok and err.code=="AUTH",tostring(err.code))
end
local db=persist.open(path,options(key))
declare(db,"samples",schema):insert({id=1,body=body})
read(db)
rejects(wrong)
read(persist.open(path,options(key)))

-- The first write allocates the one-leaf root in the first LPS3 data sector.
-- Flip a ciphertext byte on disk after every owner has closed.
local file=assert(io.open(path,"r+b"))
local offset=56*512
assert(file:seek("set",offset)==offset and file:read(4)=="LPD3")
assert(file:seek("set",offset+48)==offset+48)
local byte=assert(file:read(1)):byte()
assert(file:seek("set",offset+48)==offset+48)
assert(file:write(string.char(byte~1)))
assert(file:close())
rejects(key)
print("PASS key-file reopen, wrong key and tampered LPS3 data frame")
