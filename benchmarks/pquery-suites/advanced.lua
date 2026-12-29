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
    if operation=="caught_up" then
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
        return q:toTable()
    end
    local q=stats and query:withStats() or query
    local ids, token = {}, nil
    local totals={visited=0,relatedProbes=0,relatedCacheHits=0,pages=0,empty=0}
    repeat
        local request=token and q:after(token) or q
        local result=request:page(operation=="screen" and 20-#ids or 128,{maxCandidates=128})
        for _,id in ipairs(result.rows) do ids[#ids+1]=id end
        if stats then
            for _,k in ipairs({"visited","relatedProbes","relatedCacheHits"}) do
                totals[k]=totals[k]+result.stats[k]
            end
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
local _,stats=run(true)
print("stats",stats and stats.visited or 0,stats and stats.relatedProbes or 0,
    stats and stats.relatedCacheHits or 0,stats and stats.pages or 0,stats and stats.empty or 0,
    stats and stats.bitmapBytes or 0)
local metrics=db:cacheStats()
print("native",metrics.nativePeak,metrics.reads,metrics.syncs,metrics.bytes)
usage(0,metrics.peakPages)
local plan=query:explain()
local indexes={tostring(plan.index)}
for _,related in ipairs(plan.related or {}) do indexes[#indexes+1]=related.strategy.."/"..related.index end
print("plan",table.unpack(indexes))
db:close()
