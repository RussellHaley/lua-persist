-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- 64 high-entropy templates. Adjacent rows on each 4 KiB leaf use distinct
-- templates. A unique binary suffix binds every returned value to its key.
local lab=require("lab")
local p=require("persist")
local path,kind,n,prior=arg[1],arg[2],tonumber(arg[3]),tonumber(arg[4])
local templates={}
math.randomseed(8897)
for i=0,63 do
    local b={}
    for j=1,1496 do b[j]=string.char(math.random(0,255)) end
    templates[i]=table.concat(b)
end
local function body(id) return templates[id%64]..string.pack(">I4",id) end
local opts={provider="tree",layout="binary",compression="lz4",cachePages=tonumber(arg[5]) or 256,
    largeVolume=kind~="base" and kind~="base-read" or nil,encryption={keyRef=lab.issue(1)}}
local t=clock_ns()
local d=p.open(path,opts)
local openNs=clock_ns()-t
local c=declare(d,"items",{slot=1,fields={{"body","bytes"}}})
local function stats(op,ns)
    local m=d:cacheStats()
    local s=d:space()
    assert(s.fileBytes==(s.metadataBytes or 512)+s.liveBytes+s.previousBytes+s.reusableBytes)
    print(table.concat({"RESULT",op,n,ns,s.fileBytes,s.liveBytes,s.previousBytes,s.metadataBytes or 512,
        m.nativePeak,m.nativeBytes,m.cachePages,m.bytes,m.reads,m.syncs},","))
    usage(0,m.peakPages)
end
if kind=="overwrite" then
    local ids={1,10001,30001,n//2,n-30000,n-10000,n}
    for rev=1,4 do
        d:transaction(function()
            for _,id in ipairs(ids) do c:update(id,{body=body(id)..rev}) end
        end)
        d:cacheLimit(16,true)
        for _,id in ipairs(ids) do assert(c:get(id).body==body(id)..rev) end
    end
    d:close()
    d=p.open(path,opts)
    c=declare(d,"items",{slot=1,fields={{"body","bytes"}}})
    for _,id in ipairs(ids) do assert(c:get(id).body==body(id).."4") end
elseif kind=="build" or kind=="base" then
    assert((n-prior)%90==0)
    local start=clock_ns()
    for base=prior,n-1,90 do
        c:insertMany(90,function(i,r) r.id=base+i r.body=body(base+i) end)
    end
    stats("insert",clock_ns()-start)
else
    stats("open",openNs)
    for _,op in ipairs({"recent","wide","repeat"}) do
        for i=1,4000 do
            local id=op=="wide" and 1+(i*7919)%n or n-(i*43)%256
            local start=clock_ns()
            local row=c:get(id)
            record_time(i,clock_ns()-start)
            assert(row and row.body==body(id),id)
        end
        finish_time(op,4000)
        stats(op,0)
    end
    if kind=="verify" then
        local start=clock_ns()
        local nextId=0
        c:each(function(row)
            nextId=nextId+1
            assert(row.id==nextId and row.body==body(nextId),nextId)
        end)
        assert(nextId==n)
        stats("verify",clock_ns()-start)
    end
end
d:close()
print("PASS")
