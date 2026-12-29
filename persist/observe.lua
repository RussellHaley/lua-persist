-- Observer snapshots may coalesce. Reactions receive one job per matching
-- committed transaction, with a shared budget for the entire causal tree.
local codec=require("persist.codec")
local Sub={}
Sub.__index=Sub
function Sub:close()
    if self.closed then return end
    self.closed=true
    self.db.subs[self.id]=nil
    self.previous=nil
    if self.co and coroutine.status(self.co)=="suspended" then coroutine.close(self.co) end
end
function Sub:statistics()
    local function copy(v)
        if not v then return false end
        local out={}
        for k,x in pairs(v) do out[k]=x end
        return out
    end
    return {initial=copy(self.initialStats),refresh=copy(self.refreshStats)}
end
function Sub:pause() self.paused=true end
function Sub:resume() self.paused=false self.dirty=true self.resync=true end

local function changed(a,b,compact)
    -- Compact values have a schema byte and four revision bytes. A change
    -- in revision alone must not generate an update after coalescing.
    return a~=b and (not compact or a:sub(6)~=b:sub(6))
end
local function diff(old,new)
    local before,after=old.ids,new.ids
    if #old==#new then
        local same=true
        for i,id in ipairs(after) do
            if before[i]~=id or changed(new[i],old[i],new.compact) then same=false break end
        end
        if same then return end
    end
    local d={added={},removed={},updated={},moved={}}
    local positions,keep={},{}
    for i,id in ipairs(before) do positions[id]=i end
    local n=0
    for i,id in ipairs(after) do
        local pos=positions[id]
        if not pos then
            d.added[#d.added+1]={id=id,position=i}
        else
            n=n+1
            keep[id]=n
            if changed(new[i],old[pos],new.compact) then d.updated[#d.updated+1]={id=id,position=i} end
        end
        positions[id]=i
    end
    n=0
    for i,id in ipairs(before) do
        if not keep[id] then
            d.removed[#d.removed+1]={id=id,position=i}
        else
            n=n+1
            if keep[id]~=n then
                d.moved[#d.moved+1]={id=id,from=i,position=positions[id]}
            end
        end
    end
    if #d.added+#d.removed+#d.updated+#d.moved>0 then return d end
end

local function snapshot(sub)
    if sub.mode=="invalidate" then
        if sub.db.policy then
            sub.db.policy.check(sub.q.base or sub.q,"invalidate",nil,nil,sub.q)
        end
        return
    end
    local value,stats
    if sub.mode=="count" then value,stats=sub.q:count()
    else value,stats=sub.q:_snapshot(sub.db.maxWindow,sub.previous) end
    if sub.q.stats then
        if sub.previous==nil then sub.initialStats=stats or false
        else sub.refreshStats=stats or false end
    end
    return value
end
local function deliver(s,event)
    local db=s.db
    if db.binding then
        assert(s.binding==db.binding,"PERSIST.DENIED")
        db.policy.live(db,"observer")
        for _,list in ipairs({event.removed or {},event.updated or {},event.added or {},event.moved or {}}) do
            for _,entry in ipairs(list) do db.policy.point(s.q.base or s.q,entry.id,s.q) end
        end
    end
    s.fn(event)
end
local function refresh(s,shared)
    if s.db.env.checkKey then s.db.env:checkKey() end
    -- Reuse only identical declarative windows in this dispatch. Each
    -- subscriber still owns its previous state and receives a separate diff.
    local cache=shared and not s.q.stats and not s.db.policy and s.mode=="diff" and not s.q.filters
        and type(s.q.projection)~="function" and shared
    local now=cache and cache[s.q]
    if not now then
        if s.q.budget then
            local ok,result=pcall(snapshot,s)
            if not ok then
                if not tostring(result):find("PERSIST.BUDGET",1,true) then error(result,0) end
                s.paused=true
                deliver(s,{resync=true,invalidate=true,code="PERSIST.BUDGET",revision=s.db.revision})
                return
            end
            now=result
        else now=snapshot(s) end
        if cache then cache[s.q]=now end
    end
    local event
    if s.mode=="invalidate" then event={invalidate=true}
    elseif s.mode=="count" then
        if s.initial or now~=s.previous then event={old=s.previous,new=now} end
    elseif s.initial then
        event=diff({ids={}},now) or {added={},removed={},updated={},moved={}}
    else event=diff(s.previous,now) end
    s.previous=now
    if event then
        event.resync=s.resync
        event.revision=s.db.revision
        event.initial=s.initial
        event.from=s.revision
        deliver(s,event)
    end
    s.resync=nil
    s.initial=false
    s.revision=s.db.revision
end

local function install(DB)
function DB:_initEvents(opts)
    local limits=opts.notifications or {}
    for name,default in pairs({maxDepth=8,maxJobs=64,maxWrites=256,maxPending=128,
        maxWindow=128,maxObservers=64,maxChanges=math.maxinteger,residentChanges=128,maxReactionItems=256,maxErrors=16}) do
        local n=limits[name] or default
        assert(math.type(n)=="integer" and n>0,"PERSIST.LIMIT")
        self[name]=n
    end
    self.rules,self.queue,self.subs,self.errors={},{},{},{}
    self.explicitMaxWrites=limits.maxWrites~=nil
    self.explicitMaxChanges=limits.maxChanges~=nil
    -- RC5 allowed larger reaction lists when both write limits were raised.
    if limits.maxReactionItems==nil and self.explicitMaxWrites and self.explicitMaxChanges then
        self.maxReactionItems=math.max(256,math.min(self.maxChanges,self.maxWrites))
    end
    self.watched={}
    self.serial,self.lastObserver=0,0
end
function DB:_subscribe(q,fn,opts)
    assert(not self.indexRebuilding,"PERSIST.INDEX_MAINTENANCE")
    assert(not self.closed and not self.writer and not self.reading and not self.dispatching,
        "PERSIST.BUSY")
    assert(not q.anchor,"PERSIST.PAGE")
    local mode=opts.mode or "diff"
    assert(mode=="diff" or mode=="invalidate" or mode=="count","PERSIST.MODE")
    local n=0
    for _ in pairs(self.subs) do n=n+1 end
    assert(n<self.maxObservers,"PERSIST.OBSERVER_LIMIT")
    self.serial=self.serial+1
    local sub=setmetatable({binding=self.binding,q=q,fn=fn,db=self,id=self.serial,mode=mode,
        initial=opts.initial==true,dirty=opts.initial==true,revision=self.revision},Sub)
    sub.previous=snapshot(sub)
    self.subs[sub.id]=sub
    return sub
end

-- A stream owns one coroutine. Only the private receive token may suspend it.
function DB:_stream(q,body,opts)
    local token={}
    local function receive() return coroutine.yield(token) end
    local co=coroutine.create(function() body(receive) end)
    local sub
    local function push(event)
        local ok,wait=coroutine.resume(co,event)
        if not ok then error(wait,0) end
        if coroutine.status(co)=="dead" then sub:close()
        else assert(wait==token,"PERSIST.STREAM_YIELD") end
    end
    sub=self:_subscribe(q,push,opts)
    sub.co=co
    self.dispatching=true
    local ok,err=pcall(push)
    self.dispatching=false
    if not ok then sub:close() error(err,0) end
    return sub
end
function DB:_shutdown()
    self.dispatching=true
    for _,s in pairs(self.subs) do s:close() end
    self.dispatching=false
end

-- Reject graph cycles at registration, including routes through other rules.
local function verifyGraph(rules)
    local visiting,done={},{}
    local function visit(name)
        assert(not visiting[name],"PERSIST.REACTION_CYCLE")
        if done[name] then return end
        visiting[name]=true
        for _,rule in ipairs(rules) do
            if rule.watch==name then
                for target in pairs(rule.writes) do visit(target) end
            end
        end
        visiting[name],done[name]=nil,true
    end
    for _,rule in ipairs(rules) do visit(rule.watch) end
end

function DB:reaction(name,spec)
    assert(not self.indexRebuilding or self.journalOpening,"PERSIST.INDEX_MAINTENANCE")
    assert(not self.writer and not self.closed and not self.reading and not self.dispatching,
        "PERSIST.BUSY")
    assert(type(name)=="string" and type(spec.run)=="function" and
        self.collections[spec.watch.name]==spec.watch,"PERSIST.RULE")
    for _,r in ipairs(self.rules) do assert(r.name~=name,"PERSIST.DUPLICATE_RULE") end
    local writes={}
    for _,target in ipairs(spec.writes) do
        assert(self.collections[target],"PERSIST.COLLECTION")
        writes[target]=true
    end
    assert(not self.manifest or self.blocked,"PERSIST.RULES_FROZEN")
    if self.journal then
        assert(math.type(spec.version)=="integer" and spec.version>0,"PERSIST.RULE_VERSION")
    end
    if spec.stream then assert(self.journal,"PERSIST.JOURNAL_REQUIRED") end
    local r={name=name,version=spec.version,watch=spec.watch.name,writes=writes,run=spec.run,
        stream=spec.stream and true or nil}
    self.rules[#self.rules+1]=r
    local ok,err=pcall(verifyGraph,self.rules)
    if not ok then table.remove(self.rules) error(err,0) end
    self.watched[r.watch]=true
    return {disable=function()
        assert(not self.journal,"PERSIST.RULES_FROZEN")
        r.disabled=true
    end}
end

local function collectChanges(self,changes,batch,rev)
    local streams
    local tuner,tuning=self.tuner,batch.tuning
    local function emit(name,id,before,after)
        if tuning then tuner:_changed(tuning,name,1) end
        batch.size=batch.size+1
        if id==nil then batch.changed[name]=true return end
        local list=batch.changed[name]
        if not list then
            list={}
            batch.changed[name]=list
            for i,r in ipairs(self.rules) do
                if r.watch==name and not r.disabled then
                    if r.stream then
                        streams=streams or {}
                        streams[r]={prefix="!R"..codec.key(rev)..codec.key(i),count=0}
                    else list.materialize=true end
                end
            end
        end
        local item={id=id,operation=not before and "insert" or (after and "update" or "delete")}
        if list.materialize then
            assert(#list<self.maxReactionItems,"PERSIST.REACTION_LIMIT")
            list[#list+1]=item
        end
        if streams then
            for r,stream in pairs(streams) do
                if r.watch==name then require("persist.stream").append(self,stream,item) end
            end
        end
    end
    if self.changeStore then
        self.changeStore.each(self,emit)
        assert(batch.size==self.pendingCount,"PERSIST.CHANGE_COUNT")
    else
        local keys={}
        for k,x in pairs(changes) do
            if self.watched[x.name] then keys[#keys+1]=k
            else
                if tuning then tuner:_changed(tuning,x.name,1) end
                batch.changed[x.name]=true
                batch.size=batch.size+1
            end
        end
        table.sort(keys)
        for _,k in ipairs(keys) do
            local x=changes[k]
            emit(x.name,x.id,x.before,x.after)
        end
    end
    return streams
end

function DB:_reserve(changes,parent)
    local rev=self.revision+1
    local chain=parent and parent.chain or {root=rev,writes=0,jobs=0}
    local depth=parent and parent.depth+1 or 1
    local batch={chain=chain,jobs={},changed={},size=0}
    if self.tuner and self.pendingCount>0 then batch.tuning=self.tuner:_changes() end
    -- A single unwatched record only invalidates subscriptions. Avoid
    -- allocating a sorted key list and reaction closure on every write.
    local streams,one
    if self.pendingCount==1 and not self.changeStore then
        local _,row=next(changes)
        if row and not self.watched[row.name] then one=row.name end
    end
    if self.directChanges or one then
        batch.changed[self.directChanges or one]=true
        batch.size=self.pendingCount
        if batch.tuning then self.tuner:_changed(batch.tuning,self.directChanges or one,batch.size) end
    else
        streams=collectChanges(self,changes,batch,rev)
    end
    assert(batch.size<=self.maxChanges,"PERSIST.CHANGE_LIMIT")
    batch.charge=(parent or self.explicitMaxWrites) and batch.size or 0
    assert(batch.charge<=self.maxWrites-chain.writes,"PERSIST.WRITE_LIMIT")
    for _,r in ipairs(self.rules) do
        local list=batch.changed[r.watch]
        if list and not r.disabled then
            local path=parent and codec.copy(parent.path) or {}
            assert(not path[r.name],"PERSIST.REACTION_CYCLE")
            path[r.name]=true
            assert(depth<=self.maxDepth,"PERSIST.DEPTH_LIMIT")
            batch.jobs[#batch.jobs+1]={rule=r,chain=chain,depth=depth,path=path,
                revision=rev,items=r.stream and streams[r] or list}
        end
    end
    assert(chain.jobs+#batch.jobs<=self.maxJobs,"PERSIST.JOB_LIMIT")
    assert(#self.queue+#batch.jobs<=self.maxPending,"PERSIST.QUEUE_FULL")
    return batch
end
function DB:_publish(batch)
    if batch.manifest then self.manifest=batch.manifest end
    batch.chain.pending=batch.pending
    batch.chain.jobs=batch.chain.jobs+#batch.jobs
    batch.chain.writes=batch.chain.writes+batch.charge
    for _,job in ipairs(batch.jobs) do self.queue[#self.queue+1]=job end
    for _,s in pairs(self.subs) do
        if batch.changed[s.q.name] then
            if s.dirty or s.paused then s.resync=true end
            s.dirty=true
        end
    end
end

local function report(db,err,job,sub)
    if #db.errors==db.maxErrors then table.remove(db.errors,1) end
    local code=type(err)=="string" and err:match("PERSIST%.[A-Z_]+") or "PERSIST.CALLBACK"
    db.errors[#db.errors+1]={code=code,revision=db.revision,observer=sub and sub.id,
        reaction=job and job.rule.name,chain=job and job.chain.root}
end
function DB:dispatch(limit)
    assert(not self.indexRebuilding,"PERSIST.INDEX_MAINTENANCE")
    if self.env.checkKey then self.env:checkKey() end
    assert(not self.dispatching and not self.writer and not self.reading and not self.closed,
        "PERSIST.BUSY")
    assert(not self.blocked,"PERSIST.RECOVERY_REQUIRED")
    limit=limit or 16
    assert(math.type(limit)=="integer" and limit>0)
    self.dispatching=true
    local ids={}
    for id,s in pairs(self.subs) do
        if s.dirty and not s.paused then ids[#ids+1]=id end
    end
    -- Rotate observer priority and reserve progress for queued writes even
    -- when a busy producer continuously invalidates the earliest observer.
    table.sort(ids,function(a,b)
        local x,y=a>self.lastObserver,b>self.lastObserver
        if x~=y then return x end
        return a<b
    end)
    local readBudget=limit
    if #self.queue>0 and #ids>0 then
        if limit==1 then
            self.writerTurn=not self.writerTurn
            if self.writerTurn then readBudget=0 end
        else readBudget=limit-1 end
    end
    local shared=#ids>1 and {}
    local used=0
    for _,id in ipairs(ids) do
        if used==readBudget then break end
        local s=self.subs[id]
        if s and not s.paused then
            self.lastObserver=id
            s.dirty=false
            local ok,err=pcall(self.atomic,refresh,s,shared)
            if not ok then report(self,err,nil,s) s:close() end
            used=used+1
        end
    end
    -- Only jobs already queued at pass start can run during this pass.
    for _=1,math.min(limit-used,#self.queue) do
        local job=table.remove(self.queue,1)
        local r=job.rule
        if r.disabled then report(self,"PERSIST.SUSPENDED",job)
        else
            local ok,err=pcall(self._write,self,function(tx)
                local event={chain=job.chain.root,revision=job.revision,depth=job.depth}
                if r.stream then
                    local t=self.writer
                    event.count=job.items.count
                    event.changes=function()
                        assert(t==self.writer,"PERSIST.EXPIRED")
                        return require("persist.stream").changes(t,job.items)
                    end
                else
                    event.items={}
                    for i,x in ipairs(job.items) do event.items[i]={id=x.id,operation=x.operation} end
                end
                r.run(event,tx)
            end,job)
            if not ok then
                report(self,err,job)
                r.disabled=true
                if self.journal then
                    self.blocked=true
                    table.insert(self.queue,1,job)
                    used=used+1
                    break
                end
            end
        end
        used=used+1
    end
    self.dispatching=false
    return used
end
end
return install
