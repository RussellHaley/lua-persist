-- Durable intent and acknowledgement share the application write transaction.
-- No callbacks or executable content cross the persistence boundary.
local codec=require("persist.codec")
local function decode(s,kind)
    if s:sub(1,1)=="m" then return codec.decode(s) end
    return require("persist.intent").decode(s,kind)
end
local function signature(db)
    local rules={}
    for _,r in ipairs(db.rules) do
        rules[#rules+1]={name=r.name,watch=r.watch,writes=r.writes,version=r.version,stream=r.stream}
    end
    return codec.encode(rules)
end
local function chainKey(root) return "C"..codec.key(root) end
return function(DB)
function DB:_openJournal(t)
    self.manifest=t:get("J")
    if self.manifest then
        assert(self.journal,"PERSIST.JOURNAL_REQUIRED")
        self.blocked,self.journalOpening=true,true
    end
end
function DB:resumeReactions()
    assert(self.journal and not self.writer and not self.closed and not self.reading
        and not self.dispatching and self.blocked,"PERSIST.JOURNAL_STATE")
    assert(not self.indexRebuilding or self.journalOpening,"PERSIST.INDEX_MAINTENANCE")
    assert(signature(self)==self.manifest,"PERSIST.RULE_MISMATCH")
    local restored=self:_read(function(t)
        local queue,chains,names,counts={},{},{},{}
        for i,r in ipairs(self.rules) do
            r.streamIndex=i
            assert(not r.disabled,"PERSIST.SUSPENDED")
            names[r.name]=r
        end
        for k,raw in t:cursor("Q",false) do
            assert(not self.indexRebuilding,"PERSIST.PENDING")
            assert(#queue<self.maxPending,"PERSIST.QUEUE_FULL")
            local j=decode(raw,"Q")
            local chain=chains[j.root]
            if not chain then
                chain=decode(assert(t:get(chainKey(j.root)),"PERSIST.CHAIN"),"C")
                assert(chain.root==j.root and chain.jobs<=self.maxJobs
                    and chain.writes<=self.maxWrites,"PERSIST.CHAIN_LIMIT")
                chains[j.root]=chain
            end
            counts[j.root]=(counts[j.root] or 0)+1
            assert(j.depth<=self.maxDepth and j.revision<=self.revision,"PERSIST.JOURNAL")
            j.key,j.rule,j.chain=k,assert(names[j.name],"PERSIST.RULE_MISMATCH"),chain
            if j.rule.stream then
                local n=j.items.count
                assert(math.type(n)=="integer" and n>0 and
                    j.items.prefix=="!R"..codec.key(j.revision)..codec.key(j.rule.streamIndex),"PERSIST.JOURNAL")
            end
            queue[#queue+1]=j
        end
        for root,n in pairs(counts) do assert(n==chains[root].pending,"PERSIST.CHAIN") end
        return queue
    end)
    self.queue,self.blocked,self.journalOpening=restored,false,nil
    return #restored
end
function DB:_journalBatch(t,batch,parent)
    if not self.journal then return end
    if not self.manifest then
        batch.manifest=signature(self)
        t:put("J",batch.manifest)
    end
    local c=batch.chain
    local pending=(c.pending or 0)+#batch.jobs-(parent and 1 or 0)
    batch.pending=pending
    if parent then
        if parent.rule.stream then require("persist.stream").clear(t,parent.items) end
        t:del(parent.key)
    end
    if pending==0 then
        if parent then t:del(chainKey(c.root)) end
        return
    end
    local fmt=self.compactJournal and require("persist.intent")
    t:put(chainKey(c.root),(fmt and fmt.chain or codec.encode)({root=c.root,pending=pending,
        jobs=c.jobs+#batch.jobs,writes=c.writes+batch.charge}))
    for i,j in ipairs(batch.jobs) do
        j.key="Q"..codec.key(j.revision)..codec.key(i)
        t:put(j.key,(fmt and not j.rule.stream and fmt.job or codec.encode)({name=j.rule.name,root=c.root,depth=j.depth,
            revision=j.revision,items=j.items,path=j.path}))
    end
end
end
