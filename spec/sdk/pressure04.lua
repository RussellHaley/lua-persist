-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Disposable RAM32 store. Interrupt a growing chunk without running finalizers.
local p=require("persist")
local path,key,phase=arg[1],arg[2],arg[3]
local opts={provider="tree",layout="binary",compression="lz4",
    encryption={keyFile=key},dirtyPages=32}
local db=p.open(path,opts)
local c=declare(db,"items",{slot=1,indexes={"group"},
    fields={{"group","integer"},{"value","integer"},{"body","bytes"}}})
local function fill(i,r)
    r.id,r.group,r.value,r.body=i,i%17,3*i,("record-%08d"):format(i)
end
local function patch(row)
    if phase=="exit" and row.id==101 then os.exit(82,false) end
    return {value=row.value+1}
end
if phase=="exit" then
    local start=db.env:metrics().bytes
    assert(c:insertMany(10000,fill)==10000)
    local m=db.env:metrics()
    -- A regression to first-eligible eviction wrote more than 8 MiB here.
    assert(m.bytes-start<512*1024 and m.peakPages<=32)
    c:updateMany(c,patch,{job=true})
    error("expected process exit")
end
local jobs=db:pending()
assert(#jobs==1 and jobs[1].completed==100)
assert(c:get(100).value==301 and c:get(101).value==303)
assert(c:updateMany(c,patch,{job=jobs[1].id})==10000)
assert(#db:pending()==0 and db.env:metrics().peakPages<=32)
for i=1,10000 do
    local r=c:get(i)
    assert(r.value==3*i+1 and r.group==i%17 and r.body==("record-%08d"):format(i))
end
assert(db:syncAndClose())
print("PASS encrypted adaptive process exit, spill volume, bounded pages and resume")
