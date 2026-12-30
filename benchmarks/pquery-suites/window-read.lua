-- PTree time-window reads. IDs or exact (id, body) pairs, in order.
local persist=require("persist")
local path,key,op,city,lo,hi,trials,access=table.unpack(arg)
local db,query
local preview=op=="preview"
local screen=op~="window"
local function open()
    db=persist.open(path,{provider="tree",layout="binary",encryption={keyFile=key},
        compression="lz4",cachePages=32,dirtyPages=32})
    query=db:collection("messages"):where("unread",true)
        :where("contactId",db:collection("contacts"):where("city",city))
        :where("accountId",db:collection("accounts"):where("enabled",true))
        :between("timestamp",tonumber(lo),tonumber(hi)):orderByDescending("timestamp")
        :thenByDescending("id"):select(preview and {"id","body"} or "id")
end
local function run(observe)
    local q=observe and query:withStats() or query
    local out,token,totals={},nil,observe and {pages=0,visited=0,primaryFetches=0,
        relatedProbes=0,membershipProbes=0,decodedBytes=0,relatedCacheHits=0,indexChecks=0}
    repeat
        local result=(token and q:after(token) or q):page(screen and 20-#out or 128,{maxCandidates=128})
        for _,v in ipairs(result.rows) do out[#out+1]=v end
        if observe then
            assert(result.stats.visited<=128)
            for k,n in pairs(totals) do totals[k]=n+(result.stats[k] or 0) end
            totals.pages=totals.pages+1
        end
        token=result.next
        if arg[9]=="pace" then collectgarbage("collect") end
    until not token or screen and #out==20
    return out,totals
end
local function emit(rows,elapsed)
    if arg[9]=="pace" then collectgarbage("collect") end
    if preview then
        for i,v in ipairs(rows) do rows[i]=v.id.."/"..v.body end
    end
    print("result",elapsed,table.concat(rows,","))
end
open()
emit(run(false),0)
for i=1,tonumber(trials) do
    if access=="reopen" then db:close() open() end
    collectgarbage("collect")
    local start=clock_ns()
    local rows=run(false)
    emit(rows,clock_ns()-start)
end
local before=db:cacheStats()
collectgarbage("collect")
local base=memory_reset()
local rows,s=run(true)
local peak=memory_peak()
local after=db:cacheStats()
local p=query:explain()
assert(after.bytes==before.bytes)
print("work",s.pages,s.visited,s.primaryFetches,s.relatedProbes,s.membershipProbes,
    s.decodedBytes,s.relatedCacheHits,s.indexChecks,after.reads-before.reads,peak-base,
    peak,after.nativePeak,p.index,p.covering or false,p.deferredPrimary or false)
emit(rows,-1)
db:close()
