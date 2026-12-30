local persist = require("persist")
local path, key, operation, city, lo, hi, repeats, access = table.unpack(arg)
lo, hi, repeats = tonumber(lo), tonumber(hi), tonumber(repeats)
local db, messages, contacts, accounts, query
local paged = operation=="screen" or operation=="window"
local function open()
    db=persist.open(path,{provider="tree",layout="binary",encryption={keyFile=key},
        compression="lz4",dirtyPages=32,cachePages=32})
    messages=db:collection("messages")
    contacts=db:collection("contacts")
    accounts=db:collection("accounts")
    if operation=="joined_inbox" then
        query=messages:where("unread",true):orderByDescending("timestamp"):thenByDescending("id")
            :join(contacts:where("city","Common"),"contactId")
            :join(accounts:where("enabled",true),"accountId")
            :select(function(m,c,a) return {m.id,c.id,a.id} end):take(20)
    elseif operation=="left_history" then
        query=messages:orderByDescending("timestamp"):thenByDescending("id")
            :leftJoin(contacts:where("city","Rare"),"contactId")
            :select(function(m,c) return {m.id,c and c.id or 0} end):take(20)
    elseif operation=="cross_accounts" then
        query=contacts:where("city","Common"):orderBy("id")
            :crossJoin(accounts:where("enabled",true):orderBy("id"))
            :select(function(c,a) return {c.id,a.id} end):take(20)
    elseif operation=="unread_groups" then
        query=messages:where("unread",true):orderBy("contactId")
    elseif operation=="senders_without_unread" then
        query=messages:distinct("contactId"):except(
            messages:where("unread",true):distinct("contactId")):take(20)
    elseif operation=="caught_up" then
        query=contacts:where("id",messages,"contactId")
            :whereNot("id",messages:where("unread",true),"contactId")
    elseif operation=="orphans" then
        query=messages:whereNot("contactId",contacts)
    else
        query=messages:where("unread",true)
            :where("contactId",contacts:where("city",city))
            :where("accountId",accounts:where("enabled",true))
        if paged then
            query=query:between("timestamp",lo,hi):orderByDescending("timestamp")
                :thenByDescending("id")
        end
    end
    if paged or operation=="caught_up" or operation=="orphans" then query=query:select("id") end
end
local function mutate()
    local originalCity=contacts:get(1).city
    local ok, why=pcall(function()
        db:transaction(function()
            contacts:update(1,{city=city})
            accounts:update(1,{enabled=false})
            error("ROLLBACK_SENTINEL")
        end)
    end)
    assert(not ok and tostring(why):find("ROLLBACK_SENTINEL",1,true))
    assert(accounts:get(1).enabled and contacts:get(1).city==originalCity)
    db:transaction(function()
        contacts:update(1,{city=city})
        accounts:update(1,{enabled=false})
        messages:delete(1)
    end)
    db:close()
    open()
    assert(contacts:get(1).city==city and not accounts:get(1).enabled and not messages:get(1))
end
local function run(stats)
    if not paged then
        local q=stats and query:withStats() or query
        if operation=="count" or operation=="after_write" then return q:count() end
        if operation=="joined_inbox" or operation=="left_history" or operation=="cross_accounts" then
            local out={}
            local _,s=q:each(function(t)
                for i=1,#t do out[#out+1]=t[i] end
            end)
            return out,s
        elseif operation=="unread_groups" then
            local out={}
            local _,s=q:eachCountBy("contactId",function(id,n)
                out[#out+1],out[#out+2]=id,n
                return #out<40
            end)
            return out,s
        end
        return q:toTable()
    end
    local q=stats and query:withStats() or query
    local ids, token = {}, nil
    local totals={bitmapRows=0,bitmapBytes=0,indexChecks=0,primaryFetches=0,decodedBytes=0,visited=0,relatedProbes=0,relatedCacheHits=0,pages=0,empty=0}
    repeat
        local request=token and q:after(token) or q
        local result=request:page(operation=="screen" and 20-#ids or 128,{maxCandidates=128})
        for _,id in ipairs(result.rows) do ids[#ids+1]=id end
        if stats then
            for _,k in ipairs({"visited","relatedProbes","relatedCacheHits","primaryFetches","decodedBytes"}) do
                totals[k]=totals[k]+result.stats[k]
            end
            totals.bitmapRows=totals.bitmapRows+(result.stats.bitmapRows or 0)
            totals.bitmapBytes=totals.bitmapBytes+(result.stats.bitmapBytes or 0)
            totals.indexChecks=totals.indexChecks+(result.stats.indexChecks or 0)
            totals.pages=totals.pages+1
            if #result.rows==0 and result.next then totals.empty=totals.empty+1 end
        end
        token=result.next
    until not token or (operation=="screen" and #ids==20)
    return ids,totals
end
local function emit(result,elapsed)
    print("result",elapsed,type(result)=="table" and "ids" or "count",
        type(result)=="table" and table.concat(result,",") or result)
end
open()
if operation=="after_write" then mutate() end
emit(run(false),0)
for _=1,repeats do
    if access=="reopen" then db:close() open() end
    collectgarbage("collect")
    local start=clock_ns()
    local result=run(false)
    emit(result,clock_ns()-start)
end
local before=db:cacheStats()
collectgarbage("collect")
local base=memory_reset and memory_reset()
local observed,stats=run(true)
stats=stats or {}
if base then print("lua",base,memory_peak()-base) end
print("stats",stats and stats.visited or 0,stats and stats.relatedProbes or 0,
    stats and stats.relatedCacheHits or 0,stats and stats.pages or 0,stats and stats.empty or 0,
    stats and stats.bitmapBytes or 0)
local metrics=db:cacheStats()
print("work",metrics.reads-before.reads,metrics.bytes-before.bytes,stats.primaryFetches,stats.decodedBytes,
    stats.bitmapRows or 0,stats.sampled or 0,stats.primaryScan or false,stats.indexChecks or 0)
print("native",metrics.nativePeak,metrics.reads,metrics.syncs,metrics.bytes)
usage(0,metrics.peakPages)
print("observed",type(observed)=="table" and table.concat(observed,",") or observed)
local plan=query:explain()
-- A terminal can choose a covering route after the base query was built.
-- Keep absent counters distinct from measured zeroes on archived SDKs.
if operation=="unread_groups" or operation=="senders_without_unread" then
    print("terminal",stats.index or "unknown",tostring(stats.indexOnly),stats.indexSeeks or stats.seeks or "unknown")
end
local indexes={tostring(stats.index or plan.index or (plan.left and plan.left.index) or plan.operation)}
for _,join in ipairs(plan.joins or {}) do indexes[#indexes+1]=join.strategy.."/"..tostring(join.index) end
for _,related in ipairs(plan.related or {}) do indexes[#indexes+1]=related.strategy.."/"..related.index end
print("plan",table.unpack(indexes))
db:close()
