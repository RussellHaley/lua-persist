-- Shared reader for advanced queries, embedded visits and paged results.
-- Only a page request brings in token state and continuation handling.
local planner=require("persist.query.planner")
local less=planner.less
local M={}
local function project(row,projection)
    if not projection then return row end
    if type(projection)=="table" then
        local v={}
        for _,field in ipairs(projection) do v[field]=row[field] end
        return v
    end
    local v
    if type(projection)=="function" then v=projection(row) else v=row[projection] end
    assert(v~=nil,"PERSIST.NIL_RESULT")
    return v
end
local function match(row,filters,tx,probes,stats,read,raw)
    for _,f in ipairs(filters) do
        if f.fn then
            if (not not f.fn(row))==(f.negative or false) then return false end
        else
            local field=f.localField or f.unequal or f.field
            local value
            if read then value=read(raw,row.id,field) else value=row[field] end
            local accepted
            if f.related then accepted=probes.test(tx,value,f,probes,stats)
            else accepted=value==f.value end
            if accepted==(f.negative or false) then return false end
        end
    end
    return true
end
-- A keyed join supplies the lookup key. Compile its remaining predicates
-- once per execution using the same relationship checks as a regular query.
function M._joinMatcher(q)
    if not q.filters then return end
    local probes=planner.prepare(q,{})
    return function(row,tx,stats)
        return match(row,q.filters,tx,probes,stats)
    end
end
local function run(q,sample,fn,page,collect,bitmapCount,reader,charge,observe)
    local c=q.base or q
    local db=c.db
    if sample and not page then
        sample.path=bitmapCount and "bitmapCount" or (db.seek and "seek" or "cursor")
    end
    -- A full primary key needs no successor bound or candidate scoring.
    -- Keep the same key limit as a seek plan. Pages still validate tokens
    -- and writers still pass the ordinary plan admission checks below.
    local direct=not page and q.filters and not q.order and not q.range and c:_primaryFilter(q)
    local p
    if direct then
        local key=c.prefix..direct.key
        assert(not db.seek or #key<=256,"PERSIST.KEY_LIMIT")
        p={lo=key,index="id",equalityPrefix={"id"},reverse=false,seek=db.seek}
    else p=planner.plan(q,sample) end
    if sample then sample.index,sample.equalityCount=p.index,#p.equalityPrefix end
    local probes=planner.prepare(q,p,sample)
    if db.writer then
        -- No continuation tokens or arbitrary callbacks across staged revisions.
        assert(not page and not q.anchor and not q.order and not q.range and not q.ties
            and q.indexed and q.budget and p.index and #p.equalityPrefix>0
            and type(q.projection)~="function","PERSIST.PLAN")
        for _,f in ipairs(q.filters) do assert(f.field and not f.fn,"PERSIST.PLAN") end
        -- Memory providers build ordered directories only at commit.
        if db.provider=="memory" or db.provider=="file" then p.seek=false end
    end
    local stats={visited=0,returned=0,primaryFetches=0,decodedBytes=0,physicalBytes=false}
    if probes then stats.relatedProbes,stats.relatedCacheHits=0,0 end
    -- A set merge may close its suspended input before this function returns.
    -- Share its counters as soon as the reader starts.
    if observe then observe(stats) end
    if q.stats and db.capture then db.capture.stats=stats end
    local anchor=q.anchor
    assert(not anchor or page,"PERSIST.PAGE")
    local backwards=anchor and anchor.before or false
    local reverse=p.reverse~=backwards
    assert(p.seek or not page,"PERSIST.PLAN")
    if db.policy then
        local op=p.seek and "seek" or (p.index and "equality" or "scan")
        db.policy.query(c,q,p.index,op,reverse)
    end
    local at=reverse and p.hi or p.lo
    local strict=reverse
    local bounded=q.maxCandidates
    local limit=q.limit
    if page then
        at,strict=page:prepare(q,c,p,at,strict)
        limit=bounded and page.size or page.size+1
    end
    if collect and limit and limit<=128 and planner.nativeWindow(c,q,p) then
        local result=db:_read(function()
            local indexOnly=planner.indexOnlyWindow(c,q,p)
            local rows,visited,decoded,primary=db.env:compoundWindow(p.lo,p.hi,reverse,limit,c.read,q.projection,
                q.filters,q.budget,p.compound.prefix,#p.compound.fields,p.residual==1,indexOnly)
            stats.visited,stats.returned,stats.primaryFetches,stats.decodedBytes=visited,#rows,primary or visited,decoded
            return rows
        end)
        if sample then
            sample.path="window"
            sample.visited,sample.returned=stats.visited,stats.returned
        end
        if q.stats then return result,stats end
        return result
    end
    -- An exact primary key proves the end of the candidate set even
    -- when a residual predicate rejects that one row. Do not spend a
    -- second visit just to discover the end under a one-row budget.
    local point=p.index=="id" and p.equalityPrefix[1]=="id" and not q.order and not q.range
    -- A declarative toTable has no visitor. _read still fences a
    -- yieldable caller, and each always keeps the callback boundary.
    local visitor=not (direct and collect)
    local rows,more=(page or collect) and {},false
    local filters=q.filters or {}
    if bitmapCount then
        stats.bitmapRows,stats.bitmapBytes=0,0
        bitmapCount=not direct and p.index~="id"
    end
    local packedId=c.binary and require("persist.packed").id
    local source=(p.covering or p.deferredPrimary) and c.cover[p.index] or c
    local read,decode=source.read,source.decode
    local relations=probes and require("persist.query.relations")
    -- A declarative page can check the compact fields before allocating
    -- a result row. Only materialize matches, including for uncovered
    -- previews. Keep visitors, budgets and scoped reads on their own paths.
    local preview=page and not q.budget and not db.policy and not db.privateCollections
        and not db.rowPolicy and c.binary and q.projection~="id" and not p.deferredPrimary
    local narrow=relations and (bitmapCount or p.deferredPrimary or preview or q.projection=="id")
        and relations.narrow(filters) and read
    local scratch=narrow and {}
    local reordered=narrow and relations.reversePair(filters,probes)
    -- Wait for sustained misses. A visitor may stop without a take limit.
    local promote=relations and not page and not limit and not reader and not bitmapCount
        and relations.promoteAfter(q,c,p,narrow and collect)
    local function traverse(tx)
        if page and narrow and page:empty(tx,q,c,relations,probes,stats) then return end
        if bitmapCount then
            if narrow and not q.indexed and db.provider=="tree" and relations.dense(tx,c,filters,p,stats) then
                p.secondary,p.lo=false,c.prefix
                stats.primaryScan=true
                if sample then sample.index,sample.equalityCount=false,0 end
            end
            relations.build(tx,filters,probes,stats)
        end
        -- Native cursors enforce the whole prefix in C. A range or resume
        -- key needs its own seek boundary, and writers see staged revisions.
        local stream=not direct and not point and not anchor and not q.range and not db.writer
            and not db.policy and not db.privateCollections and (db.provider=="tree" or db.provider=="mapped")
        local custom=db.provider=="custom"
        local cursor=not direct and (stream or not p.seek) and tx:cursor(p.lo,reverse)
        if direct and sample then sample.path="point" end
        while not limit or stats.returned<limit do
            assert(not q.budget or stats.visited<q.budget,"PERSIST.BUDGET")
            local k,v
            if direct then
                k,v=p.lo,tx:get(p.lo)
                if not v then break end
            else
                if cursor then k,v=cursor()
                else k,v=tx:seek(at,reverse,strict) end
                -- A protected adapter may return an adjacent physical key
                -- on a seek miss. Reject it before charging or fetching.
                -- Equality cursors enforce their own opaque prefix.
                if not k or (not cursor and ((reverse or custom) and less(k,p.lo)
                    or (not reverse or custom) and not less(k,p.hi))) then break end
            end
            at,strict=k,true
            if charge then charge() end
            stats.visited=stats.visited+1
            if p.secondary then
                local projected
                if c.cover and c.cover[p.index] then
                    local ref,pos=string.unpack(">s2",v)
                    if p.covering or p.deferredPrimary then projected=v:sub(pos) end
                    v=ref
                end
                if p.compact and v=="" then
                    v=k:sub(-5)
                    assert(v:byte()==105,"PERSIST.STALE_INDEX")
                end
                k=c.binary and c.prefix..v or v
                if db.rowPolicy then db.policy.resource(c,k,q) end
                if projected then v=projected
                else
                    v=assert(tx:get(k),"PERSIST.STALE_INDEX")
                    stats.primaryFetches=stats.primaryFetches+1
                end
            elseif db.rowPolicy then db.policy.resource(c,k,q) end
            stats.decodedBytes=stats.decodedBytes+#v
            local id=packedId and packedId(k,4)
            local row
            if narrow then
                row=scratch
                row.id=id
            else
                row=read and read(v,id) or decode(v,id).data
            end
            local order=reordered and math.type(id)=="integer" and reordered or filters
            local accepted=match(row,order,tx,probes,stats,narrow,v)
            if accepted then
                if page and stats.returned==page.size then more=true break end
                stats.returned=stats.returned+1
                if p.deferredPrimary then
                    local raw=assert(tx:get(k),"PERSIST.STALE_INDEX")
                    stats.primaryFetches=stats.primaryFetches+1
                    stats.decodedBytes=stats.decodedBytes+#raw
                    row=c.read and c.read(raw,id) or c.decode(raw,id).data
                elseif preview and narrow then
                    row=read(v,id)
                end
                local value=project(row,q.projection)
                if page then
                    rows[#rows+1]=value
                    if not bounded then page.keys[#rows]=at end
                elseif collect then rows[#rows+1]=value
                elseif fn and fn(value,row.id)==false then break end
            end
            if promote and stats.relatedProbes>=promote then
                stats.bitmapRows,stats.bitmapBytes=0,0
                relations.build(tx,filters,probes,stats)
                -- Let Lua reclaim transient index keys before a growing
                -- output array needs both its old and new storage. Respect
                -- callers that omit or stop the collector.
                if promote==1024 and stats.bitmapRows>=1024 and collectgarbage
                    and collectgarbage("isrunning") then
                    collectgarbage("step",0)
                end
                promote=nil
            end
            if point then break end
            -- Bounded pages never look ahead. Even a rejected candidate
            -- advances the continuation, including on a zero-result page.
            if bounded and (stats.visited>=bounded or stats.returned==page.size) then
                more=true
                break
            end
        end
    end
    if reader then traverse(reader) else db:_read(traverse,visitor) end
    if sample then
        sample.visited,sample.returned=stats.visited,stats.returned
        sample.relatedProbes,sample.relatedCacheHits=stats.relatedProbes,stats.relatedCacheHits
        sample.bitmapRows,sample.bitmapBytes=stats.bitmapRows,stats.bitmapBytes
        sample.boundedPage=page and bounded~=nil
        sample.emptyContinuation=sample.boundedPage and more and stats.returned==0
        sample.extraMatch=more and not bounded and 1 or 0
    end
    if not page then
        local result=collect and rows or stats.returned
        if q.stats then return result,stats end
        return result
    end
    return page:finish(q,c,rows,stats,more,at)
end
M._run=run
-- A multi-input operation owns the read and fences every callback once.
-- Count candidates before filtering so a rejected row costs a visit too.
function M._visitIn(tx,q,fn,charge,observe)
    local db=q.db
    assert(tx and db.reading and not db.writer,"PERSIST.PLAN")
    assert(not db.policy and not db.privateCollections and not db.sensitiveGC
        and not db.rowPolicy and not db.env.checkKey,"PERSIST.DENIED")
    return run(q,nil,fn,nil,nil,nil,tx,charge,observe)
end
function M.visit(q,fn,sample,collect)
    local db=(q.base or q).db
    if not db.writer then return run(q,sample,fn,nil,collect) end
    local ok,n,stats=pcall(run,q,nil,fn,nil,collect)
    if not ok then
        -- A caught admission failure must not commit any preceding writes.
        db.failed=true
        error(n,0)
    end
    return n,stats
end
local function count(q,sample)
    return run(q,sample,nil,nil,nil,true)
end
function M.count(q)
    local db=q.db
    if db.tuner then return db.tuner:_query(q,"bitmapCount",nil,count) end
    return count(q)
end
local function collect(q,sample)
    local rows,stats=M.visit(q,nil,sample,true)
    if stats then return rows,stats end
    return rows
end
function M.toTable(q)
    local tuner=(q.base or q).db.tuner
    if tuner then return tuner:_query(q,"seek",q.limit,collect) end
    return collect(q)
end
return M
