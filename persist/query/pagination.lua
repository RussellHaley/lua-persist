-- Only page requests load this module. Tokens expire with their caller's
-- reference and bind one query shape to a collection and database revision.
local codec=require("persist.codec")
local run=require("persist.query.executor")._run
local tokens=setmetatable({},{__mode="k"})
local Page={}
Page.__index=Page

function Page:prepare(q,c,p,at,strict)
    local anchor,db=q.anchor,c.db
    local bounded=q.maxCandidates
    local backwards=anchor and anchor.before or false
    assert(not bounded or not backwards,"PERSIST.PAGE")
    assert(type(q.projection)~="function","PERSIST.PLAN")
    for _,f in ipairs(q.filters or {}) do assert(not f.fn,"PERSIST.PLAN") end
    self.signature=codec.encode({order=q.order,ties=q.ties,filters=q.filters,range=q.range,
        projection=q.projection,index=p.index,scope=db.scope,bounded=bounded and true})
    if not bounded then self.keys={} end
    if anchor then
        local token=tokens[anchor.token]
        assert(token and token.binding==db.binding and token.c==c and
            token.signature==self.signature and token.before==backwards,"PERSIST.TOKEN")
        assert(token.rev==db.revision,"PERSIST.STALE")
        self.spent,self.mapState=token.spent,token.mapState
        return token.key,true
    end
    return at,strict
end

-- Share one private map across validated forward continuations. A replay
-- may advance the build. The fixed secondary prefix orders IDs, so only
-- the interval through the last scanned ID is complete during a build.
local function pageMap(tx,filters,probes,state,stats,relations)
    if state and state.done then
        if state.filter then probes[filters[state.filter]].bitmap=state end
        return state
    end
    local id=require("persist.packed").id
    local wordBits=relations.wordBits
    if not state then
        for i,f in ipairs(filters) do
            local probe=probes[f]
            local prefix=probe and probe.membership
            if prefix and #prefix<=251 then
                local low,high,n=relations.span(tx,probe.collection.prefix,id)
                if not n then return {done=true} end
                local words=table.create and table.create(n) or {}
                state={filter=i,prefix=prefix,low=low,high=high,words=words}
                stats.bitmapBytes=n*(wordBits//8)
                break
            end
        end
        if not state then return {done=true} end
    end
    local prefix=state.prefix
    stats.bitmapRows=0
    for i=1,128 do
        local key=tx:seek(state.last or prefix,false,state.last~=nil)
        if not key or key:sub(1,#prefix)~=prefix then
            state.done=true
            state.through=nil
            break
        end
        assert(#key==#prefix+5 and key:byte(#prefix+1)==105,"PERSIST.STALE_INDEX")
        local value=id(key,#prefix+1)
        assert(value>=state.low and value<=state.high,"PERSIST.STALE_INDEX")
        local offset=value-state.low
        local index=offset//wordBits+1
        state.words[index]=(state.words[index] or 0) | (1<<(offset%wordBits))
        state.last,state.through=key,value
        stats.bitmapRows=i
    end
    probes[filters[state.filter]].bitmap=state
    return state
end

-- Prove emptiness once on the first page. Only the first relationship
-- can participate, and only when its key is guaranteed to be a valid ID.
local function empty(tx,c,filters,probes,stats)
    for _,f in ipairs(filters) do
        if f.related then
            local other=probes[f].collection
            local cond=f.conditions
            if f.negative or f.right~="id" or not cond or #cond~=1 then return end
            local key=cond[1]
            if not other.indexes[key.field] then return end
            local prefix=other:_secondary(key.field)..key.key
            if #prefix>256 then return end
            local first=tx:seek(prefix,false,false)
            stats.indexChecks=1
            if first and first:sub(1,#prefix)==prefix then return false end
            if f.localField=="id" then return true end
            for _,def in ipairs(codec.decode(c.schema).fields) do
                if def[1]==f.localField then return def[2]=="integer" end
            end
            return
        end
    end
end

-- Small first screens stay on direct probes. Long forward pages can
-- amortize an indexed membership map without an unbounded build page.
function Page:empty(tx,q,c,relations,probes,stats)
    if q.budget then return end
    if not q.anchor and empty(tx,c,q.filters,probes,stats) then return true end
    local db=c.db
    if q.maxCandidates and q.range and db.provider=="tree" and not db.policy
        and not db.privateCollections and not db.rowPolicy and not db.sensitiveGC and not db.writer then
        self.spent=self.spent or 0
        if self.mapState or self.spent>=1024 then
            self.mapState=pageMap(tx,q.filters,probes,self.mapState,stats,relations)
        end
    end
end

function Page:finish(q,c,rows,stats,more,at)
    local anchor,db,keys=q.anchor,c.db,self.keys
    local backwards=anchor and anchor.before
    if backwards then
        for i=1,#rows//2 do
            local j=#rows+1-i
            rows[i],rows[j]=rows[j],rows[i]
            keys[i],keys[j]=keys[j],keys[i]
        end
    end
    local function issue(key,before)
        if key then
            local t={}
            tokens[t]={binding=db.binding,key=key,c=c,signature=self.signature,before=before,rev=db.revision}
            return t
        end
    end
    local result={rows=rows,stats=q.stats and stats or nil}
    if q.maxCandidates then
        if more then result.next=issue(at,false) end
        if self.spent and result.next then
            local token=tokens[result.next]
            token.spent=math.min(1024,self.spent+stats.relatedProbes)
            token.mapState=self.mapState
        end
        return result
    end
    if (backwards and more) or (not backwards and anchor) then result.previous=issue(keys[1],true) end
    if backwards or more then result.next=issue(keys[#keys],false) end
    return result
end

local M={}
function M.page(q,n)
    assert(math.type(n)=="integer" and n>0 and n<=128 and not q.limit,"PERSIST.PAGE")
    local tuner=(q.base or q).db.tuner
    local page=setmetatable({size=n},Page)
    if tuner then return tuner:_query(q,"page",n,run,nil,page) end
    return run(q,nil,nil,page)
end
return M
