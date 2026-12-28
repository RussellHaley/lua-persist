-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local p=require("persist")
local path,phase=arg[1],arg[2]
local opts={provider="tree",layout="binary",compression="lz4",cachePages=256,
    encryption={keyRef=require("lab").issue(1)}}
local d=p.open(path,opts)
local c=declare(d,"messages",{slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}})
for i=1,400 do
    local id=1+(i*7919)%100000
    if phase=="verify" then
        assert(c:get(id).body=="edit"..id)
        assert(c:where("stamp",-id):first().id==id)
        assert(not c:where("stamp",id):first())
    end
end
if phase=="measure" then
    for _,field in ipairs({"body","stamp"}) do
        local start=d:cacheStats()
        for i=1,400 do
            local id=1+(i*7919)%100000
            local patch=field=="body" and {body="edit"..id} or {stamp=-id}
            local t=clock_ns()
            c:update(id,patch)
            record_time(i,clock_ns()-t)
        end
        finish_time(field,400)
        local m=d:cacheStats()
        print(("STORE,%d,%d,%d,%d"):format(m.bytes-start.bytes,m.syncs-start.syncs,
            d:space().fileBytes,m.nativePeak))
        usage(0,m.peakPages)
    end
end
d:close()
print("PASS")
