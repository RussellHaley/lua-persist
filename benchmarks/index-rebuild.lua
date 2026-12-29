-- Seed or time one offline rebuild. The launcher copies the seed outside the timer.
local persist=require("persist")
local rebuild=require("persist.index_rebuild")
local path,key,mode,n,rows,bytes,profile,action,interrupt=table.unpack(arg)
n,rows,bytes,interrupt=assert(tonumber(n)),assert(tonumber(rows)),assert(tonumber(bytes)),tonumber(interrupt) or 0
local image=path
local opts={provider="tree",layout="binary",compression="lz4",encryption={keyFile=key},
    cachePages=profile=="pc" and 256 or 32,dirtyPages=profile=="pc" and 64 or 32}
local schema={slot=1,indexes={"rank"},cover={rank={"label"}},fields={
    {"rank","integer"},{"label","bytes"},{"body","bytes"}}}

-- The NOR harness uses an encrypted simulated partition.
if nor then
    path=nor.device(path,key,mode=="seed")
    opts.dirtyPages=nil
end
if mode=="seed" then
    local db=persist.open(path,opts)
    local items=db:create("items",schema)
    for base=0,n-1,12 do
        assert(items:insertMany(math.min(12,n-base),function(offset,row)
            local id=base+offset
            row.id,row.rank=id,id*7919%100003
            row.label=("record-%08d"):format(id)
            row.body=row.label:rep(4)
        end))
    end
    assert(db:syncAndClose())
    if nor then nor.save(image) end
    return
end

local start=clock_ns()
if profile~="pc" then
    collectgarbage("incremental",120,200,12)
    if _VERSION=="Lua 5.5" then collectgarbage("param","pause",120) end
end
local db=persist.open(path,opts)
local commits=0
if action=="resume" then
    local state=assert(rebuild.status(db))
    assert(state.mode==mode and state.collection=="items" and state.index=="rank" and not state.done)
else
    rebuild.start(db,"items","rank",{mode=mode})
    commits=1
end
local step,cuts,total
local budget={rows=rows,bytes=bytes}
local steps=0
repeat
    step=rebuild.step(db,budget)
    commits,steps=commits+1,steps+1
    if profile~="pc" then collectgarbage("step",32) end
    if action=="interrupt" and steps==interrupt and not step.done and not step.published then
        local stats=db:cacheStats()
        print(("PARTIAL,%d,%d,%d,%d,%d,%d"):format(clock_ns()-start,stats.bytes,stats.syncs,
            stats.nativePeak,commits,collectgarbage("count")*1024))
        io.stdout:flush()
        -- Leave the open owner behind after a durable checkpoint.
        os.exit(76)
    end
    if step.published and not cuts then
        local stats=db:cacheStats()
        cuts={clock_ns()-start,stats.bytes,stats.syncs}
    end
until step.done
assert(step.verified==n and cuts)
local stats=db:cacheStats()
assert(db:syncAndClose())
local device=nor and nor.stats() or {0,0,0,0}
db=persist.open(path,opts)
local items=db:collection("items")
total=clock_ns()-start
usage(0,0)
local found=items:where("rank",7919):select("label"):first()
assert(not rebuild.status(db) and items:count()==n and found=="record-00000001")
db:close()
print(("VERIFIED,%d"):format(step.verified))
print(("REBUILD,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d"):format(
    cuts[1],total,cuts[2],stats.bytes,cuts[3],stats.syncs,
    stats.nativePeak,commits,device[1],device[2],device[3],device[4]))
