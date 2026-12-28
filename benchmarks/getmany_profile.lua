-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Random-100 attribution. Seed one inbox, then run one timed phase per process.
package.path="./?.lua;./?/init.lua"
package.cpath="./build/host/pool/?.so;./build/host/?.so"
if arg[7] then
    package.loaded.lp_native=assert(package.loadlib(arg[7],"luaopen_lp_native"))()
end
local persist=arg[6] and arg[6]~="" and assert(loadfile(arg[6]))() or require("persist")
local mode,path,keyfile,count,fixture=arg[1],arg[2],arg[3],tonumber(arg[4]),arg[5]
local contacts=count//10
local db=persist.open(path,{provider="tree",layout="binary",compression="lz4",encryption={keyFile=keyfile}})
assert(db:cacheStats().cacheLimit==32)
local messages=declare(db,"messages",{slot=2,indexes={"stamp"},fields={
    {"stamp","integer"},{"peer","integer"},{"read","boolean"},{"body","bytes"},
}})
local f=assert(io.open(fixture,"rb"))
local bodies={}
for i=0,63 do bodies[i]=assert(f:read(96)) end
f:close()
if mode=="seed" then
    for first=1,count,25 do
        messages:insertMany(math.min(25,count-first+1),function(i,row)
            local id=first+i-1
            row.id,row.stamp,row.peer,row.read,row.body=id,id,id%contacts,false,bodies[id%64]
        end)
    end
    assert(messages:count()==count and db:syncAndClose())
    print("PASS")
    return
end

local function primary(id)
    assert(type(id)=="number" or type(id)=="string","PERSIST.ID")
    return messages.prefix..messages.key(id)
end
local batches,keys,raw={},{},{}
local state=8913
for batch=1,40 do
    batches[batch],keys[batch]={},{}
    for i=1,100 do
        state=(state*1664525+1013904223)&0xffffffff
        local id=1+((state*count)>>32)
        batches[batch][i],keys[batch][i]=id,primary(id)
    end
end

local function validate(row,id)
    assert(row and row.id==id and row.stamp==id and row.peer==id%contacts and
        row.read==false and row.body==bodies[id%64])
end

if mode=="resident_wrapped" or mode=="resident_direct" then
    db:_read(function(t)
        for batch=1,40 do
            raw[batch]={}
            for i=1,100 do raw[batch][i]=assert(t:get(keys[batch][i])) end
        end
    end)
end

local function fetch(batch,prepacked)
    return db:_read(function(t)
        local values={}
        for i=1,100 do
            values[i]=t:get(prepacked and keys[batch][i] or primary(batches[batch][i]))
        end
        return values
    end)
end

local function resident(batch,direct)
    local ids,values=batches[batch],raw[batch]
    local rows={}
    if direct then
        for i=1,100 do
            rows[i]={id=ids[i],found=true,value=messages.read(values[i],ids[i])}
        end
    else
        for i=1,100 do
            rows[i]={id=ids[i],found=true,value=messages.decode(values[i],ids[i]).data}
        end
    end
    return rows
end

local function direct_api(batch)
    local ids=batches[batch]
    local n=require("persist.ranges").array(ids,0,256,"PERSIST.BATCH")
    local read=messages.read
    return db:_read(function(t)
        local rows={}
        for i=1,n do
            local id=ids[i]
            local value=t:get(primary(id))
            rows[i]={id=id,found=value~=nil,value=value and read(value,id)}
        end
        return rows
    end)
end

-- One-pass primary-key encoding, isolated from the decoder candidate.
local function packed_key_api(batch)
    local ids=batches[batch]
    local n=require("persist.ranges").array(ids,0,256,"PERSIST.BATCH")
    local prefix,pack=messages.prefix,string.pack
    return db:_read(function(t)
        local rows={}
        for i=1,n do
            local id=ids[i]
            local key=math.type(id)=="integer" and id>=-2147483647-1 and id<=2147483647
                and pack(">c3Bi4",prefix,105,id~(-2147483647-1)) or primary(id)
            local value=t:get(key)
            rows[i]={id=id,found=value~=nil,value=value and messages.decode(value,id).data}
        end
        return rows
    end)
end

local phases={
    api=function(batch) return messages:getMany(batches[batch]) end,
    api_direct=direct_api,
    api_packed_key=packed_key_api,
    fetch=function(batch) return fetch(batch,false) end,
    prekey_fetch=function(batch) return fetch(batch,true) end,
    resident_wrapped=function(batch) return resident(batch,false) end,
    resident_direct=function(batch) return resident(batch,true) end,
}
local run=assert(phases[mode])
local fetched=mode=="fetch" or mode=="prekey_fetch"
collectgarbage("collect")
local before=db:cacheStats()
for batch=1,40 do
    local start=clock_ns()
    local result=run(batch)
    record_time(batch,clock_ns()-start)
    assert(#result==100)
    for i=1,100 do
        local record,id=result[i],batches[batch][i]
        if fetched then validate(messages.read(record,id),id)
        else
            assert(record.found and record.id==id)
            validate(record.value,id)
        end
    end
end
finish_time(mode,40)
local after=db:cacheStats()
print("CACHE",after.reads-before.reads,after.hits-before.hits,after.evictions-before.evictions,
    after.nativePeak,after.cacheBytes)
assert(db:syncAndClose())
usage(0,after.peakPages)
print("PASS")
