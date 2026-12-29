-- Bulk operations share the ordinary writer. Only a named or automatically
-- registered job may open a sequence of independent transactions.
local M={}
local function less(a,b)
    for i=1,math.min(#a,#b) do
        local x,y=a:byte(i),b:byte(i)
        if x~=y then return x<y end
    end
    return #a<#b
end
local function detach(row,snapshot)
    if snapshot then
        -- The decoder supplied a fresh callback table. Save its original
        -- scalars in the reusable private snapshot before exposing it.
        for k in pairs(snapshot) do snapshot[k]=nil end
        for k,v in pairs(row) do snapshot[k]=v end
        return row
    end
    local detached={}
    for k,v in pairs(row) do detached[k]=v end
    return detached
end
local function matches(c,q,row,snapshot)
    local detached=not c.flat
    if q.filters then
        for _,f in ipairs(q.filters) do
            if f.fn then
                if not detached then row,detached=detach(row,snapshot),true end
                if not f.fn(row) then return end
            elseif row[f.field]~=f.value then return end
        end
    end
    local r=q.range
    if r then
        local v=row[r.field]
        if r.prefix then
            if type(v)~="string" or v:sub(1,#r.prefix)~=r.prefix then return end
        else
            if v==nil then return end
            local k=c.key(v)
            if not ((less(r.low,k) or (r.includeLow and r.low==k))
                and (less(k,r.high) or (r.includeHigh and k==r.high))) then return end
        end
    end
    return row,detached
end
local function execute(c,op,sig,opts,step)
    local db=c.db
    assert(type(opts)=="table" and opts.progressive==nil and
        (opts.onError==nil or type(opts.onError)=="function"),"PERSIST.BULK_OPTIONS")
    assert(not db.policy and not db.inBulkCallback,"PERSIST.DENIED")
    if opts.job~=nil and opts.job~=false then
        assert(not db.writer,"PERSIST.JOB_SCOPE")
        return require("persist.jobs").run(c,op,sig,opts,step)
    end
    assert(not opts.chunkSize and not opts.onProgress,"PERSIST.BULK_OPTIONS")
    local function run()
        local state={completed=0,examined=0}
        -- This operation owns the writer, walks each ID at most once and
        -- disallows reentrant writes. Only collection invalidation is needed.
        if db.singlePass and not db.watched[c.name] then db.directChanges=c.name end
        assert(step(state,math.maxinteger),"PERSIST.BUDGET")
        return state.completed
    end
    if db.writer then return run() end
    return db:transaction(function()
        db.singlePass=op=="updateMany" or (sig.total and sig.total>256)
        return run()
    end)
end
local function call(c,op,sig,opts,step)
    opts=opts or {}
    local db=c.db
    local own=type(opts)=="table" and opts.onError and not opts.job and not db.writer and not db.capture
    if own then db.capture={phase="read",certainty="none"} end
    local ok,n,id=pcall(execute,c,op,sig,opts,step)
    local capture=db.capture
    if own then db.capture=nil end
    if ok then return n,id end
    if db.writer then db.failed=true end
    if type(opts)=="table" and not opts.job and type(opts.onError)=="function" then
        local e=require("persist.failure").describe(n,capture or {phase="mutation",certainty="aborted"})
        e.completed,e.resumable=0,false
        pcall(db.atomic,opts.onError,e)
    end
    error(n,0)
end
function M.insert(c,n,fill,opts,bulk)
    assert(math.type(n)=="integer" and n>=0 and type(fill)=="function","PERSIST.FILL")
    return call(c,"insertMany",{total=n},opts,function(s,limit)
        local count=math.min(n-s.completed,limit)
        bulk(c,count,fill,s.completed)
        s.completed=s.completed+count
        s.examined=s.completed
        return s.completed==n
    end)
end
-- The native writer keeps one private encoded row. A nil result means
-- end of collection, false hands text keys back to the normal scanner.
local function scanUpdates(c,q,fn,stage,s,limit,source,decodeId,low,high)
    local db,t=c.db,c.db.writer
    -- Resolve the active route after any offline rebuild. Only one uncovered
    -- index can use native maintenance. The codec checks its field types.
    local route,first,second
    if c.directField then
        first=c.directField
        route=c:_secondary(first)
    elseif c.compounds and #c.compounds==1 and not next(c.indexes) and not c.cover then
        local spec=c.compounds[1]
        if spec.compact and #spec.fields==2 then
            route,first,second=spec.prefix,spec.fields[1],spec.fields[2]
        end
    end
    local after,upper=s.lastKey
    if low then
        -- The native integer scan seeks strictly after a primary key.
        -- Resume from the later of the lower boundary and the saved key.
        local lower=decodeId(low,4)
        upper=decodeId(high,4)
        if q.range.includeLow then
            low=lower>(-2147483647-1) and c.prefix..c.key(lower-1) or nil
        end
        if low and (not after or less(after,low)) then after=low end
    end
    local nextItem,tryPatch,guard <close> = t:updates(c.read,c.prefix,after,db.revision+1,route,first,second)
    if not nextItem then return limit end
    local examined,before,done=0,db.pendingCount,false
    local maxChanges,capture=db.maxChanges,db.capture
    local filtered=q.filters or (not upper and q.range)
    for _=1,limit do
        local data=nextItem()
        if not data then done=data==nil or upper~=nil break end
        if upper and (data.id>upper or (data.id==upper and not q.range.includeHigh)) then
            done=true
            break
        end
        examined=examined+1
        if filtered then data=matches(c,q,data) end
        if data then
            local patch=fn(data)
            if patch~=nil then
                local changed,k,v=tryPatch(patch,db.pendingCount<maxChanges,capture)
                if changed then
                    db.pendingCount=db.pendingCount+1
                elseif changed==nil then
                    -- An index, optional field or unsupported patch needs the
                    -- full staging rules. Never invoke the callback twice.
                    v=v or t:get(k)
                    local id=decodeId(k,#c.prefix+1)
                    source.key,source.raw,source.before=k,v,c.decode(v,id)
                    stage(c,id,patch,"update",source.before.rev,nil,true,source)
                end
            end
        end
    end
    if examined>0 then s.lastKey=nextItem(true) end
    s.completed,s.examined=s.completed+(db.pendingCount-before),s.examined+examined
    if not done then return limit-examined end
end
local function primaryBounds(c,q)
    local db=c.db
    if db.policy or db.privateCollections then return end
    local id
    for _,f in ipairs(q.filters or {}) do
        -- A predicate can see earlier rows or edit the ID used by later
        -- predicates. Keep the original traversal and evaluation order.
        if f.fn then return end
        if f.field=="id" and not id then id=f.key end
    end
    if id then
        local key=c.prefix..id
        -- Native providers can reject a lookup for an oversized key.
        -- Keep the original scan for such predicates.
        if not db.seek or #key<=256 or db.provider=="memory" or db.provider=="file" then
            return key
        end
    end
    local r=q.range
    if r and r.field=="id" and not r.prefix then
        return nil,c.prefix..r.low,c.prefix..r.high
    end
end
function M.update(c,q,fn,opts,stage)
    assert(type(q)=="table" and (q.base or q)==c and type(fn)=="function","PERSIST.PLAN")
    assert(not (q.extendedFilters or q.order or q.anchor or q.ties or q.indexed or q.projection or q.stats or q.budget or q.limit),
        "PERSIST.PLAN")
    local sig={filters={},range=q.range}
    for _,f in ipairs(q.filters or {}) do
        assert(not (f.fn and opts and opts.job),"PERSIST.PLAN")
        if not f.fn then sig.filters[#sig.filters+1]={field=f.field,value=f.value} end
    end
    local db=c.db
    return call(c,"updateMany",sig,opts,function(s,limit)
        local t=db.writer
        local cursor
        local prefix,prefixBytes=c.prefix,#c.prefix
        local decodeId=c.binary and require("persist.packed").id
        local source={row={},merged={}}
        local point,low,high=primaryBounds(c,q)
        local integers=low and c.binary and low:byte(4)==105
        if not point and (not low or integers) and db.directChanges and c.read and t.updates and not c.counts then
            -- Unwind the scan guard even if a callback throws inside the
            -- transaction coroutine. A yielded coroutine is closed by atomic.
            db.inBulkCallback=true
            local ok,remaining=pcall(scanUpdates,c,q,fn,stage,s,limit,source,decodeId,low,high)
            db.inBulkCallback=nil
            if not ok then error(remaining,0) end
            if not remaining then return true end
            limit=remaining
        end
        local snapshot=db.directChanges and c.flat and {}
        local reuse=snapshot and c.read and {}
        local start,strict=s.lastKey or prefix,s.lastKey~=nil
        local excludeLow=low and not q.range.includeLow
        if low and less(start,low) then start,strict=low,excludeLow end
        if not point and (not t.seek or db.provider=="memory" or db.provider=="file" or
                (low and #start>256)) then
            cursor=t:cursor(prefix,false)
        end
        local function nextRow()
            local k,v
            if point then
                if s.lastKey and not less(s.lastKey,point) then return end
                k,v=point,t:get(point)
                if not v then return end
            elseif cursor then
                k,v=cursor()
                while k and (less(k,start) or (strict and k==start)) do k,v=cursor() end
            else
                k,v=t:seek(start,false,strict)
            end
            if not k or k:sub(1,prefixBytes)~=prefix or
                (high and (less(high,k) or (not q.range.includeHigh and k==high))) then return end
            return k,v
        end
        for _=1,limit do
            local k,v=nextRow()
            if not k then return true end
            local id=decodeId and decodeId(k,prefixBytes+1)
            local row=reuse
            if row then row.data,row.rev=c.read(v,id)
            else row=c.decode(v,id) end
            id=row.data.id
            s.lastKey,s.examined=k,s.examined+1
            start,strict=k,true
            db.inBulkCallback=true
            local input,detached=matches(c,q,row.data,snapshot)
            local patch
            if input then patch=fn(detached and input or detach(input,snapshot)) end
            if patch~=nil then
                assert(type(patch)=="table","PERSIST.PATCH")
                -- Only scalar rows can share their decoded before-image
                -- with staging. Nested callback values are independently decoded.
                if snapshot then row.data=snapshot end
                source.key,source.raw,source.before=k,v,c.flat and row or nil
                local rev=stage(c,id,patch,"update",row.rev,nil,true,source)
                if rev then s.completed=s.completed+1 end
            end
            db.inBulkCallback=nil
        end
        return nextRow()==nil
    end)
end
return M
