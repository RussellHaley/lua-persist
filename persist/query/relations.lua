-- Loaded only by relationship queries. State belongs to one reader.
local M={}
local planner=require("persist.query.planner")

-- Match a whole equality prefix with one seek. Unconstrained suffixes
-- are fine, but a residual filter would require scanning duplicate keys.
local function probePlan(c,f,sample)
    if f.right=="id" then return {index="id",prefix=c.prefix,suffix=""} end
    local fixed,n={},1
    for _,item in ipairs(f.conditions or {}) do
        assert(item.field~=f.right and not fixed[item.field],"PERSIST.PLAN")
        fixed[item.field]=item.key
        n=n+1
    end
    if n==1 and c.indexes[f.right] then
        return {index=f.right,prefix=c:_secondary(f.right),suffix=""}
    end
    for _,spec in ipairs(c.compounds or {}) do
        local prefix,part=spec.prefix,""
        for i=1,n do
            local field=spec.fields[i]
            if field==f.right then prefix,part=prefix..part,""
            elseif fixed[field] then
                part=part..(spec.compact and planner.squeeze(fixed[field]) or fixed[field])
            else break end
            if i==n then
                return {index=spec.name,prefix=prefix,suffix=part,compact=spec.compact}
            end
        end
    end
    if sample then sample.missingRelated=f end
    error("PERSIST.NO_INDEX")
end

function M.prepare(q,p,sample,writer)
    local db=q.db
    local probes
    for _,f in ipairs(q.filters) do
        if f.related then
            probes=probes or {entries=0,bytes=0,test=M.test}
            assert(db.seek and db.writer==writer,"PERSIST.PLAN")
            local c=assert(db.collections[f.related],"PERSIST.PLAN")
            local probe=probePlan(c,f,sample)
            probe.collection,probe.cache=c,{}
            -- Portable providers rebuild their sorted directory at commit.
            -- Cursor reads consult the staged rows, including newly added keys.
            if writer and (db.provider=="memory" or db.provider=="file") then
                probe.stagedCursor=true
            end
            -- A regular binary secondary key ends with the exact encoded
            -- primary ID. Probe the whole key inside the current reader.
            local conditions=f.conditions
            if f.right=="id" and c.binary and conditions and #conditions==1
                    and (db.provider=="tree" or db.provider=="mapped")
                    and not db.policy and not db.privateCollections then
                local check=conditions[1]
                if c.indexes[check.field] then
                    local prefix=c:_secondary(check.field)..check.key
                    if #prefix<=256 then probe.membership=prefix end
                end
            end
            probes[f]=probe
            p.related=p.related or {}
            p.related[#p.related+1]={index=probe.index,negative=f.negative or false,
                strategy=f.right=="id" and "get" or "seek",
                membership=probe.membership and conditions[1].field}
            if sample then sample.related=p.related end
        end
    end
    return probes
end

local function matches(c,raw,id,checks,stats)
    stats.decodedBytes=stats.decodedBytes+#raw
    if c.read and #checks==1 then
        local f=checks[1]
        return c.read(raw,id,f.field)==f.value
    end
    local row=c.read and c.read(raw,id) or c.decode(raw,id).data
    for _,f in ipairs(checks) do
        if row[f.field]~=f.value then return false end
    end
    return true
end

-- Limit dense bitmap words across the whole traversal. A word's Lua
-- representation and table overhead depend on the VM and allocator.
local wordBits=math.maxinteger==2147483647 and 32 or 64
local maxWords=4096//(wordBits//8)

-- Packed integer IDs sort before string IDs. Check both endpoints, then
-- bound the span before subtraction, including on 32-bit Lua.
M.wordBits=wordBits
function M.span(tx,prefix,packedId,remaining)
    remaining=remaining or maxWords
    if remaining<=0 then return end
    local first=tx:seek(prefix,false,false)
    local last=tx:seek(planner.successor(prefix),true,true)
    local tag=prefix.."i"
    if not first or not last or first:sub(1,#tag)~=tag or last:sub(1,#tag)~=tag then return end
    local low,high=packedId(first,#tag),packedId(last,#tag)
    local limit=remaining*wordBits-1
    if low<=high and (low>math.maxinteger-limit or high<=low+limit) then
        return low,high,(high-low)//wordBits+1
    end
end

function M.build(tx,filters,probes,stats)
    local packedId=require("persist.packed").id
    local remaining=maxWords
    for _,f in ipairs(filters) do
        local probe=probes[f]
        if probe and f.right=="id" and probe.collection.binary then
            local c=probe.collection
            local prefix=c.prefix
            local low,high,n=M.span(tx,prefix,packedId,remaining)
            if n then
                local words=table.create and table.create(n) or {}
                for i=1,n do words[i]=0 end
                local checks=f.conditions
                -- A single indexed equality enumerates exactly the
                -- matching IDs, including for covered index values.
                if checks and #checks==1 and c.indexes[checks[1].field] then
                    local at=c:_secondary(checks[1].field)..checks[1].key
                    if #at<=256 then prefix,checks=at,nil end
                end
                for key,raw in tx:cursor(prefix,false) do
                    local id=packedId(key,#prefix+1)
                    assert(id>=low and id<=high,"PERSIST.STALE_INDEX")
                    stats.bitmapRows=stats.bitmapRows+1
                    if not checks or matches(c,raw,id,checks,stats) then
                        local offset=id-low
                        local index=offset//wordBits+1
                        words[index]=words[index] | (1<<(offset%wordBits))
                    end
                end
                -- The complete map supersedes the cached point decisions.
                -- Keep the shared cache limits conservative on fallback.
                if next(probe.cache) then probe.cache={} end
                probe.bitmap={low=low,high=high,words=words}
                remaining=remaining-n
                stats.bitmapBytes=stats.bitmapBytes+n*(wordBits//8)
            end
        end
    end
end

-- The cache is per reader. Share both limits across all predicates, and
-- keep probing after saturation without growing the retained key set.
function M.test(tx,value,f,probes,stats)
    if value==nil then return false end
    local probe=probes[f]
    local bitmap=probe.bitmap
    if bitmap and math.type(value)=="integer" and value>=-2147483647-1 and value<=2147483647
            and (not bitmap.through or value<=bitmap.through) then
        if value<bitmap.low or value>bitmap.high then return false end
        local offset=value-bitmap.low
        return ((bitmap.words[offset//wordBits+1] or 0) & (1<<(offset%wordBits)))~=0
    end
    local c=probe.collection
    assert(f.right~="id" or type(value)~="boolean","PERSIST.ID")
    -- Repeated packed integer IDs need no string allocation on a hit.
    -- Integer slots cannot alias encoded string keys. Only validated misses
    -- enter the cache, charged at their full encoded size as before.
    local key
    if not c.binary or math.type(value)~="integer" then key=c.key(value) end
    local slot=key or value
    local hit=probe.cache[slot]
    if hit~=nil then
        stats.relatedCacheHits=stats.relatedCacheHits+1
        return hit
    end
    key=key or c.key(value)
    stats.relatedProbes=stats.relatedProbes+1
    if probe.membership and #probe.membership+#key<=256 then
        -- A longer secondary key may not fit even when the ID does.
        hit=tx:get(probe.membership..key)~=nil
        stats.membershipProbes=(stats.membershipProbes or 0)+1
    elseif f.right=="id" then
        local at=probe.prefix..key
        assert(#at<=256,"PERSIST.KEY_LIMIT")
        local raw=tx:get(at)
        hit=raw~=nil
        if hit and f.conditions then
            hit=matches(c,raw,value,f.conditions,stats)
        end
    else
        local at=probe.prefix..(probe.compact and planner.squeeze(key) or key)..probe.suffix
        assert(#at<=256,"PERSIST.KEY_LIMIT")
        local first
        if probe.stagedCursor then first=tx:cursor(at,false)()
        else first=tx:seek(at,false,false) end
        hit=first~=nil and first:sub(1,#at)==at
    end
    if f.localField~="id" and probes.entries<64 and probes.bytes+#key<=2048 then
        probe.cache[slot]=hit
        probes.entries,probes.bytes=probes.entries+1,probes.bytes+#key
    end
    return hit
end
-- These terminals cannot expose a row to a callback. The compact reader
-- validates every field even when it only returns a scalar.
function M.narrow(filters)
    for _,f in ipairs(filters) do
        if f.fn or type(f.localField or f.unequal or f.field)~="string" then return false end
    end
    return true
end

-- Only unrestricted reads may trade probes for a one-time map build.
-- Keep the earlier threshold for single-relation primary ID lists.
function M.promoteAfter(q,c,p,idList)
    local db,filters=c.db,q.filters
    if db.provider~="tree" or q.budget then return end
    if #filters==1 then
        if idList and not p.index and filters[1].right=="id" then return 128 end
        return
    end
    if not c.binary or not c.read or q.range or p.index=="id" or db.writer
        or db.policy or db.privateCollections or db.sensitiveGC or db.rowPolicy
        or db.env.checkKey or type(q.projection)=="function" or not M.narrow(filters) then return end
    local n=0
    for _,f in ipairs(filters) do
        if f.related and f.right=="id" and db.collections[f.related].binary then
            n=n+1
            if n==2 then return 1024 end
        end
    end
end

-- In A(id) AND NOT B(id), first reject IDs with a B. Both lookups
-- use the same foreign key. Keep the original order for long text keys.
function M.reversePair(filters,probes)
    local a,b=filters[1],filters[2]
    if #filters==2 and a.related and a.related==b.related and not a.negative and b.negative
            and a.localField=="id" and b.localField=="id" and a.right==b.right
            and a.right~="id" and not a.conditions and b.conditions then
        local x,y=probes[a],probes[b]
        if #x.prefix+#x.suffix+5<=256 and #y.prefix+#y.suffix+5<=256 then return {b,a} end
    end
end

-- A dense boolean index often costs more than scanning the primary
-- once. Pilot at most 64 primary records inside the same snapshot.
function M.dense(tx,c,filters,p,stats)
    if not p.secondary or p.compound or p.covering or #p.equalityPrefix~=1 then return end
    -- Reject rows outside the index before any relationship can run.
    -- Never move a potentially failing probe ahead of an equality.
    local first=filters[1]
    if first.field~=p.index or type(first.value)~="boolean" then return end
    local packedId=require("persist.packed").id
    local hits=0
    stats.sampled=0
    for pass=1,2 do
        local nextRow=tx:cursor(c.prefix,pass==2)
        for _=1,32 do
            local key,raw=nextRow()
            if not key then return end
            stats.sampled=stats.sampled+1
            stats.decodedBytes=stats.decodedBytes+#raw
            if c.read(raw,packedId(key,4),first.field)==first.value then hits=hits+1 end
        end
    end
    return hits>=38
end

return M
