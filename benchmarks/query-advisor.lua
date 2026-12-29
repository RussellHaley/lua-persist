-- Matched disposable stores. Invoke with a fresh path prefix, a disposable
-- key file, and the label of the crypto provider loaded via LUA_CPATH.
local persist=require("persist")
local tuner=require("persist.tuner")
local index=require("persist.index")
local codec=require("persist.codec")
local prefix,keyFile,crypto=table.unpack(arg)
assert(prefix and keyFile and (crypto=="mbedtls" or crypto=="openssl"))
local rowCount,folderCount,readLoops,writeCalls=1000,31,4,20
local options={provider="tree",layout="binary",compression="lz4",cachePages=32,
    encryption={keyFile=keyFile}}
local original={"archived","folder"}
local labels={current="Current query",rewrite="Existing folder index",compound="New compound index"}

local function fresh(path)
    local file=io.open(path,"rb")
    if file then file:close() error("Disposable path exists: "..path) end
end

local function clone(src,dst)
    fresh(dst)
    local input=assert(io.open(src,"rb"))
    local output=assert(io.open(dst,"wb"))
    while true do
        local bytes=input:read(65536)
        if not bytes then break end
        assert(output:write(bytes))
    end
    assert(input:close())
    assert(output:close())
end

local function row(id)
    return {id=id,archived=id%10==0,folder=id%folderCount,
        body=("Message %04d "):format(id)..string.rep("x",83)}
end

local expected,encoded={},{}
for folder=0,folderCount-1 do expected[folder]={} end
for id=1,rowCount do
    local entry=row(id)
    if not entry.archived then
        local matches=expected[entry.folder]
        matches[#matches+1]=entry
    end
end
for folder=0,folderCount-1 do encoded[folder]=codec.encode(expected[folder]) end

local function query(c,folder,order)
    local values={archived=false,folder=folder}
    local q=c
    for _,field in ipairs(order) do q=q:where(field,values[field]) end
    return q:requireIndex()
end

local function visitProbe(path,order)
    local profile=tuner.new()
    local measured={}
    for name,value in pairs(options) do measured[name]=value end
    measured.tuner=profile
    local db=persist.open(path,measured)
    local c=db:collection("messages")
    for folder=0,folderCount-1 do
        assert(codec.encode(query(c,folder,order):toTable())==encoded[folder],"query result parity")
    end
    local samples=profile:snapshot().queries
    assert(#samples==1 and samples[1].measured==folderCount,"visit coverage")
    db:close()
    return samples[1]
end

local seed=prefix.."-seed.lpt"
fresh(seed)
local seedDb=persist.open(seed,options)
seedDb:create("messages",{slot=1,indexes={"archived","folder"},
    fields={{"archived","boolean"},{"folder","integer"},{"body","bytes"}}})
for first=1,rowCount,25 do
    seedDb:transaction(function(tx)
        for id=first,first+24 do tx.messages:insert(row(id)) end
    end)
end
local advice=tuner.queryAdvice(query(seedDb:collection("messages"),1,original))
local candidate=assert(advice.newIndex,"compound candidate required")
assert(candidate.status=="needs replay")
assert(seedDb:syncAndClose())

local bestOrder=original
local bestVisits=visitProbe(seed,original).visited
for _,variant in ipairs(advice.alternatives) do
    local visits=visitProbe(seed,variant.filterOrder).visited
    if visits<bestVisits then bestOrder,bestVisits=variant.filterOrder,visits end
end
assert(bestOrder~=original and bestOrder[1]=="folder","expected a cheaper existing index")

local writePhases={
    function(c,i) c:insert(row(rowCount+i)) end,
    function(c,i) c:delete(rowCount+i) end,
    function(c,i) c:update(i,{folder=(i+1)%folderCount}) end,
    function(c,i) c:update(i,{body=("Edited message %04d "):format(i)..string.rep("y",76)}) end,
}
local written={}
for id=1,rowCount do
    local entry=row(id)
    if id<=writeCalls then
        entry.folder=(id+1)%folderCount
        entry.body=("Edited message %04d "):format(id)..string.rep("y",76)
    end
    written[id]=entry
end
local expectedWrites=codec.encode(written)

local function trial(arm,repeatNumber)
    local path=("%s-%d-%s.lpt"):format(prefix,repeatNumber,arm)
    clone(seed,path)
    local buildBytes=0
    if arm=="compound" then
        local db=persist.open(path,options)
        local before=db:cacheStats().bytes
        local job=index.start(db,{operation=candidate.operation,collection=candidate.collection,
            name=candidate.name,definition=candidate.definition})
        while not job.done do
            job=index.step(db,{rows=64,bytes=32768})
            assert(not job.paused,job.reason)
        end
        assert(job.published and job.verified==rowCount)
        buildBytes=db:cacheStats().bytes-before
        assert(db:syncAndClose())
    end
    local order=arm=="current" and original or bestOrder
    local observed=visitProbe(path,order)
    local selected=({current="archived",rewrite="folder",compound=candidate.name})[arm]
    assert(observed.index==selected,"unexpected plan")
    local db=persist.open(path,options)
    local c=db:collection("messages")
    local queries={}
    for folder=0,folderCount-1 do
        queries[folder+1]=query(c,folder,order)
        queries[folder+1]:toTable()
    end
    local returned,started=0,os.clock()
    for _=1,readLoops do
        for _,q in ipairs(queries) do returned=returned+#q:toTable() end
    end
    local cpuNs=math.floor((os.clock()-started)*1e9+0.5)
    assert(returned==observed.returned*readLoops)
    local writeBytes={}
    local beforeWrites=db:cacheStats()
    for phase,apply in ipairs(writePhases) do
        local before=db:cacheStats().bytes
        for i=1,writeCalls do apply(c,i) end
        writeBytes[phase]=db:cacheStats().bytes-before
    end
    local afterWrites=db:cacheStats()
    assert(db:syncAndClose())
    db=persist.open(path,options)
    assert(codec.encode(db:collection("messages"):toTable())==expectedWrites,"write result parity")
    db:close()
    print(table.concat({crypto,repeatNumber,arm,observed.index,observed.measured,observed.visited,
        observed.returned,folderCount*readLoops,cpuNs,writeCalls,writeBytes[1],
        writeBytes[2],writeBytes[3],writeBytes[4],buildBytes,labels[arm],"accepted",
        "Trusted Standard replay","match",writeCalls*#writePhases,
        afterWrites.syncs-beforeWrites.syncs,afterWrites.nativePeak,
        crypto=="mbedtls" and "Mbed TLS" or "OpenSSL"},","))
end

local rotations={
    {"current","rewrite","compound"},{"rewrite","compound","current"},{"compound","current","rewrite"},
    {"current","compound","rewrite"},{"compound","rewrite","current"},{"rewrite","current","compound"},
}
print("crypto,trial,arm,index,probeReads,visits,returned,timedReads,cpuNs,writeCalls,insertBytes,deleteBytes,rekeyBytes,unrelatedBytes,buildBytes,"
    .."armLabel,catalog,catalogScope,parity,writeOps,syncs,peakNativeBytes,group")
for n,arms in ipairs(rotations) do
    for _,arm in ipairs(arms) do trial(arm,n) end
end
