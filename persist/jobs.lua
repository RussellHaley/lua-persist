-- Durable, explicitly resumed bulk work. Only the caller can supply executable
-- work; the store retains a description and a checkpoint.
local codec=require("persist.codec")
local J={}
local counter="!job:sequence"
local storeKey="!job:store"
local records="!job:record:"
local pending="!job:pending:"
local function check(db)
    assert(not db.closed and not db.writer and not db.reading and not db.dispatching
        and not db.legacySource,"PERSIST.BUSY")
    assert((db.provider=="file" or db.provider=="tree" or db.provider=="mapped"
        or db.provider=="sqlite" or db.provider=="lmdb") and not db.policy
        and not db.privateCollections and not db.sensitiveGC,"PERSIST.DENIED")
end
local function valid(id)
    assert(type(id)=="string" and #id==41 and id:match("^J[0-9A-F]+$"),"PERSIST.JOB_ID")
    return id
end
local function get(t,id)
    return codec.decode(assert(t:get(records..valid(id)),"PERSIST.JOB_MISSING"))
end
local function checkpoint(db,key,s)
    local raw=codec.encode(s)
    db.writer:put(key,raw)
    db.internalWrite=true
    return raw
end
local function current(t,key,s,raw)
    local stored=assert(t:get(key),"PERSIST.JOB_MISSING")
    if stored==raw then return s end
    return codec.decode(stored)
end
local function write(db,fn)
    local own=not db.capture
    if own then db.capture={phase="read",certainty="none"} end
    local ok,result=pcall(db.transaction,db,fn)
    if not ok then db.jobFailureCertainty=db.capture.certainty end
    if own then db.capture=nil end
    db.internalWrite=nil
    if not ok then error(result,0) end
    return result
end
local function reset(db)
    if db.capture and db.capture.certainty=="committed" then
        db.capture.certainty,db.capture.phase="none","read"
    end
end
function J.newJob(db)
    check(db)
    return write(db,function()
        local t=db.writer
        local n=tonumber(t:get(counter) or "0")
        assert(math.type(n)=="integer" and n>=0 and n<2147483647,"PERSIST.JOB_LIMIT")
        n=n+1
        local store=t:get(storeKey)
        if not store then
            -- A collision-resistant namespace for accidental cross-store use.
            -- This identifier grants no authority.
            store=("%08X%08X%08X%08X"):format(math.random(0,2147483647),
                math.random(0,2147483647),math.random(0,2147483647),math.random(0,2147483647))
            t:put(storeKey,store)
        end
        local id=("J%s%08X"):format(store,n)
        assert(not t:get(records..id),"PERSIST.JOB_ID")
        t:put(counter,tostring(n))
        checkpoint(db,records..id,
            {id=id,status="reserved",completed=0,examined=0,revision=db.revision+1})
        t:put(pending..id,"1")
        return id
    end)
end
function J.status(db,id)
    check(db)
    return db:_read(function(t) return get(t,id) end)
end
function J.pending(db,limit,after)
    check(db)
    assert(math.type(limit)=="integer" and limit>=1 and limit<=256,"PERSIST.JOB_LIMIT")
    if after~=nil then valid(after) end
    return db:_read(function(t)
        local rows={}
        if after and t.seek then
            local key=pending..after
            while #rows<limit do
                local k=t:seek(key,false,true)
                if not k or k:sub(1,#pending)~=pending then break end
                local id=k:sub(#pending+1)
                rows[#rows+1]=get(t,id)
                key=k
            end
            return rows
        end
        for key in t:cursor(pending,false) do
            local id=key:sub(#pending+1)
            if not after or id>after then
                rows[#rows+1]=get(t,id)
                if #rows==limit then break end
            end
        end
        return rows
    end)
end
function J.abandon(db,id)
    check(db)
    return write(db,function()
        local s=get(db.writer,id)
        assert(s.status=="reserved" or s.status=="running","PERSIST.JOB_STATE")
        s.status,s.revision="abandoned",db.revision+1
        checkpoint(db,records..id,s)
        db.writer:del(pending..id)
        return s
    end)
end
local function notify(db,fn,event,s,signature)
    if fn then
        local info={status=event,id=s.id,completed=s.completed,examined=s.examined,
            total=signature.total,revision=s.revision}
        db.atomic(fn,info)
    end
end
local function automaticLimit(c,operation,direct)
    local db=c.db
    local limit=math.min(db.maxChanges,operation=="insertMany" and 128 or (direct and 2000 or 500))
    if db.explicitMaxWrites then limit=math.min(limit,db.maxWrites) end
    if not direct then limit=math.min(limit,db.residentChanges) end
    if db.watched[c.name] then
        for _,rule in ipairs(db.rules) do
            if rule.watch==c.name and not rule.stream and not rule.disabled then
                return math.min(limit,db.maxReactionItems)
            end
        end
    end
    return limit
end
function J.run(c,operation,signature,opts,step)
    local db=c.db
    opts=opts or {}
    check(db)
    assert(not db.jobRunning,"PERSIST.BUSY")
    assert(operation=="insertMany" or operation=="updateMany","PERSIST.JOB_OPERATION")
    assert(type(signature)=="table" and type(step)=="function","PERSIST.JOB_SIGNATURE")
    local automatic=not opts.chunkSize
    local size=opts.chunkSize or math.min(40,db.maxChanges)
    assert(math.type(size)=="integer" and size>0 and size<=db.maxChanges,"PERSIST.CHANGE_LIMIT")
    assert(opts.source==nil or (type(opts.source)=="string" and #opts.source>0 and #opts.source<=256),
        "PERSIST.JOB_SOURCE")
    assert(opts.onProgress==nil or type(opts.onProgress)=="function","PERSIST.JOB_CALLBACK")
    assert(opts.onError==nil or type(opts.onError)=="function","PERSIST.JOB_CALLBACK")
    local id=opts.job
    assert(id==true or type(id)=="string","PERSIST.JOB_ID")
    local description=codec.encode({operation=operation,collection=c.name,schema=c.schema,
        signature=signature,source=opts.source or false})
    db.jobRunning=true
    db.jobFailureCertainty=nil
    local ok,result=pcall(function()
        if id==true then id=J.newJob(db) reset(db) else valid(id) end
        local key,pendingKey=records..id,pending..id
        local raw=db:_read(function(t) return assert(t:get(key),"PERSIST.JOB_MISSING") end)
        local s=codec.decode(raw)
        if s.status=="completed" and s.description==description then
            notify(db,opts.onProgress,"completed",s,signature)
            return s.completed
        end
        if s.status=="reserved" then
            write(db,function()
                local a=current(db.writer,key,s,raw)
                assert(a.status=="reserved","PERSIST.JOB_STATE")
                a.operation,a.collection,a.total=operation,c.name,signature.total
                a.description,a.status,a.revision=description,"running",db.revision+1
                raw,s=checkpoint(db,key,a),a
            end)
            reset(db)
            notify(db,opts.onProgress,"started",s,signature)
            reset(db)
        else
            assert(s.status=="running" and s.description==description,"PERSIST.JOB_MISMATCH")
            assert(s.completed==0 and s.examined==0 or s.revision==db.revision,"PERSIST.STALE")
            notify(db,opts.onProgress,"resumed",s,signature)
        end
        local adaptive,pressured,cooldown=nil,false,0
        local function chunk()
            local t=db.writer
            local a=current(t,key,s,raw)
            assert(a.status=="running" and a.description==description
                and (a.completed==0 and a.examined==0 or a.revision==db.revision),"PERSIST.STALE")
            if automatic and adaptive==nil then
                adaptive=t.pressure~=nil and select(2,t:pressure())~=nil
            end
            local direct=operation=="updateMany" and not db.watched[c.name]
            local limit
            if adaptive then
                limit=automaticLimit(c,operation,direct)
                size=math.min(size,limit)
            end
            local before,examined=a.completed,a.examined
            if direct then db.directChanges=c.name end
            local done=step(a,size)
            if direct and db.pendingCount==0 then db.directChanges=nil end
            assert(type(done)=="boolean" and math.type(a.completed)=="integer"
                and a.completed>=before and a.completed-before<=size
                and math.type(a.examined)=="integer" and a.examined>=examined
                and a.examined-examined<=size
                and (done or a.completed>before or a.examined>examined),"PERSIST.JOB_PROGRESS")
            a.status=done and "completed" or "running"
            a.revision=db.revision+1
            raw,s=checkpoint(db,key,a),a
            if done then t:del(pendingKey) end
            if adaptive and not done then
                local dirty,dirtyLimit,spilled=t:pressure()
                -- Require repeated spills before reducing the next chunk.
                if spilled then
                    if pressured then
                        size=math.max(math.min(40,limit),size//2)
                        cooldown=2
                    end
                elseif cooldown>0 then cooldown=cooldown-1
                elseif direct then
                    -- Estimate the next request from observed page use.
                    -- Leave room for write preparation and changes in row density.
                    local target=math.max(1,dirtyLimit*3//4)
                    local estimate=size*target//math.max(1,dirty)
                    size=math.max(math.min(40,limit),math.min(limit,estimate,size+math.max(1,size//2)))
                elseif dirty<=dirtyLimit*85//100 then
                    size=math.min(limit,size+math.max(1,size//2))
                end
                pressured=spilled
            end
        end
        while s.status=="running" do
            assert(s.completed==0 and s.examined==0 or s.revision==db.revision,"PERSIST.STALE")
            write(db,chunk)
            reset(db)
            notify(db,opts.onProgress,s.status=="completed" and "completed" or "running",s,signature)
            if s.status~="completed" then reset(db) end
        end
        return s.completed
    end)
    db.jobRunning=nil
    if not ok then
        if opts.onError then
            -- Preserve the original failure and its commit certainty.
            local state
            if type(id)=="string" and #id==41 and id:match("^J[0-9A-F]+$") then
                local readOk,v=pcall(J.status,db,id)
                if readOk then state=v end
            end
            local code=type(result)=="string" and result:match("PERSIST%.([A-Z_]+)") or "JOB_CALLBACK"
            local certainty=db.jobFailureCertainty or (db.capture and db.capture.certainty) or "none"
            pcall(db.atomic,opts.onError,{code=code,id=type(id)=="string" and id or nil,
                completed=state and state.completed or 0,
                resumable=state~=nil and (state.status=="reserved" or state.status=="running")
                    and certainty~="unknown" and not db.blocked
                    and (state.completed==0 and state.examined==0 or state.revision==db.revision),
                certainty=certainty})
        end
        db.jobFailureCertainty=nil
        error(result,0)
    end
    db.jobFailureCertainty=nil
    return result,id
end
return J
