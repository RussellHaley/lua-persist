-- Each process mutates one private copy, checks rollback and reopens it.
local persist=require("persist")
local path,key,operation,total,stamp,width,trials=table.unpack(arg)
total,stamp,width,trials=tonumber(total),tonumber(stamp),tonumber(width),tonumber(trials)
local opts={provider="tree",layout="binary",compression="lz4",
    encryption={keyFile=key},cachePages=32,dirtyPages=32}
local db=persist.open(path,opts)
local c=db:collection("messages")
local function make(id)
    return {id=id,timestamp=stamp+1+(id-total)//3,contactId=(id%997)+1,
        accountId=id%256+1,unread=true,body=string.rep("A",96)}
end
local function change(id,row)
    if operation=="flag" then return {unread=not row.unread} end
    if operation=="account" then return {accountId=row.accountId%256+1} end
    if operation=="move" then return {timestamp=stamp+1+id} end
    if operation=="body" then return {body=string.rep("Z",96)} end
end
local function write(batch)
    db:transaction(function()
        for _,item in ipairs(batch) do
            if operation=="insert" then c:insert(item.data)
            elseif operation=="delete" then c:delete(item.id)
            else c:update(item.id,item.data) end
        end
    end)
end
local function check(row,expected)
    if not expected then assert(not row) return end
    for k,v in pairs(expected) do assert(row[k]==v,k) end
end
-- Input reads and table assembly take place before opening the measured handle.
local batches={}
for i=0,trials do
    local batch={}
    for j=1,width do
        local offset=i*width+j
        local id=operation=="insert" and total+offset or total-offset+1
        local old=c:get(id)
        local data,expected
        if operation=="insert" then
            assert(not old)
            data=make(id)
            expected=data
        elseif operation~="delete" then
            data=assert(change(id,old))
            expected=old
            for k,v in pairs(data) do assert(old[k]~=v) expected[k]=v end
        else assert(old) end
        batch[j]={id=id,data=data,expected=expected}
    end
    batches[i]=batch
end
db:close()
db=persist.open(path,opts)
c=db:collection("messages")
write(batches[0])
for i=1,trials do
    local before=db:cacheStats()
    collectgarbage("collect")
    local base=memory_reset()
    local start=clock_ns()
    write(batches[i])
    local elapsed=clock_ns()-start
    local peak=memory_peak()
    local after=db:cacheStats()
    print("write",i,elapsed,after.bytes-before.bytes,after.reads-before.reads,
        after.syncs-before.syncs,after.dirtySpills-before.dirtySpills,peak-base,peak,after.nativePeak)
end
assert(db:syncAndClose())
db=persist.open(path,opts)
c=db:collection("messages")
for i=0,trials do
    for _,item in ipairs(batches[i]) do
        local row=c:get(item.id)
        check(row,item.expected)
        if row then c:_verifyEntries(row) end
    end
end
local saved=c:get(1)
local committed,err=pcall(function()
    db:transaction(function()
        c:update(1,{unread=not saved.unread,accountId=saved.accountId%256+1})
        error("TEST_ROLLBACK")
    end)
end)
assert(not committed and tostring(err):find("TEST_ROLLBACK",1,true))
check(c:get(1),saved)
c:_verifyEntries(saved)
db:close()
print("verified")
