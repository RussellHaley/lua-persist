-- Lazy distinct values and ordered set merges over a single reader.
local keys=require("persist.query.keys")
local check,finish,fieldName,callback=keys.check,keys.finish,keys.fieldName,keys.callback
local scalar,less,sortedKeys=keys.scalar,keys.less,keys.sortedKeys
local ordered,keyIndex,integerKey,visitKeys=keys.ordered,keys.keyIndex,keys.integerKey,keys.visitKeys
local M={}
local Set={}
Set.__index=Set

local function distinct(q,field)
    if getmetatable(q)==Set then
        assert(field==nil,"PERSIST.PROJECTION")
        return q
    end
    assert(type(q)=="table" and q.db,"PERSIST.PLAN")
    local db=check(q)
    local c=q.base or q
    assert(db.collections[c.name]==c and (q==c or getmetatable(q)==require("persist.query")),"PERSIST.PLAN")
    if field~=nil then
        fieldName(field)
        assert(not q.projection or q.projection==field,"PERSIST.PROJECTION")
        q=q:select(field)
    end
    assert(type(q.projection)=="string" or type(q.projection)=="function","PERSIST.PROJECTION")
    local input,stream=ordered(q,q.projection)
    return setmetatable({db=db,op="distinct",input=input,streaming=stream,stats=q.stats},Set)
end
M.distinct=distinct
local function combine(a,b,op)
    a,b=distinct(a),distinct(b)
    assert(a.db==b.db,"PERSIST.PLAN")
    return setmetatable({db=a.db,op=op,left=a,right=b,streaming=a.streaming and b.streaming,
        stats=a.stats or b.stats},Set)
end
function M.union(a,b) return combine(a,b,"union") end
function M.intersect(a,b) return combine(a,b,"intersect") end
function M.except(a,b) return combine(a,b,"except") end
local function derive(q,key,v)
    local copy={}
    for k,x in pairs(q) do copy[k]=x end
    copy[key]=v
    return setmetatable(copy,Set)
end
function Set:take(n)
    assert(math.type(n)=="integer" and n>=0,"PERSIST.LIMIT")
    return derive(self,"limit",math.min(n,self.limit or n))
end
function Set:requireBounded(n)
    assert(math.type(n)=="integer" and n>0,"PERSIST.BUDGET")
    return derive(self,"budget",n)
end
function Set:withStats() return derive(self,"stats",true) end
-- Resolve routes on each execution. A shared visit budget observes the
-- original input order and duplicate counts, so keep its original traversal.
local function setIndex(q,bounded)
    if bounded or not q.streaming then return end
    if q.input then return keyIndex(q.input,q.input.projection) end
    if q.op~="except" then return end
    local a,b=q.left,q.right
    if a.limit or b.limit or a.budget or b.budget then return end
    local left,right=a.input,b.input
    if not left or not right or left.base~=right.base or left.filters
        or left.projection~=right.projection then return end
    local p=keyIndex(right,right.projection)
    if p and p.tag and keyIndex(left,left.projection) then return p end
end
local function describe(p,q,plan)
    p.index,p.covering,p.indexOnly=plan.index,true,true
    p.strategy=q.input and "keyDistinct" or "keyExcept"
end
local function explain(q,bounded)
    bounded=bounded or q.budget
    local p={operation=q.op,streaming=q.streaming,limit=q.limit,budget=q.budget}
    if q.input then p.input=q.input:explain()
    else p.left,p.right=explain(q.left,bounded),explain(q.right,bounded) end
    local plan=setIndex(q,bounded)
    if plan then describe(p,q,plan) end
    return p
end
function Set:explain() return explain(self) end

-- A minus A:where(flag, value) on the same integer field. The compound
-- index stores (integer, boolean, ID) in that order. Visit at most two
-- keys per integer, independent of the number of duplicate records.
local function keyExcept(tx,plan,emit,charge,stats)
    local prefix=plan.prefix
    local offset=#prefix+1
    local native=plan.compact and tx.nextFlag
    local successor=not native and require("persist.query.planner").successor
    local last,matched,token=nil,false,nil
    while true do
        if stats and stats.indexSeeks then stats.indexSeeks=stats.indexSeeks+1 end
        if native then
            token=native(tx,prefix,token,matched)
            if not token then break end
        else
            local at=token and successor(prefix..(matched and token:sub(1,-2) or token)) or prefix
            local key=tx:seek(at,false,false)
            if not key or key:sub(1,offset-1)~=prefix then break end
            local _,pos=integerKey(key,offset,plan.compact)
            token=key:sub(offset,pos)
        end
        charge()
        local value=integerKey(token,1,plan.compact)
        if last and last~=value and not matched and emit(last)==false then return end
        last,matched=value,token:byte(-1)==plan.tag
    end
    if last and not matched then emit(last) end
end

-- Merge one value per side. The right reader is a private pull adapter for
-- the push visitor API. Close it on cancellation and never accept a yield
-- from an application predicate or projection as a scalar.
local walk
local closeReader={__close=function(r) coroutine.close(r.thread) end}
local function merge(q,tx,emit,charge,bounded,stats)
    local marker={}
    local right <close> = setmetatable({thread=coroutine.create(function()
        walk(q.right,tx,function(v) coroutine.yield(marker,v) end,charge,bounded,stats)
    end)},closeReader)
    local function pull()
        local ok,tag,v=coroutine.resume(right.thread)
        if not ok then error(tag,0) end
        if coroutine.status(right.thread)=="dead" then return nil end
        assert(tag==marker,"PERSIST.YIELD")
        return v
    end
    local union=q.op=="union"
    local b,started,matched,stop
    local function send(v)
        if emit(v)==false then stop=true return false end
    end
    walk(q.left,tx,function(a)
        if not started or matched then b,started,matched=pull(),true,false end
        while b~=nil and less(b,a) do
            if union and send(b)==false then return false end
            b=pull()
        end
        if b==nil and q.op=="intersect" then return false end
        matched=a==b
        if matched then
            if q.op~="except" then return send(a) end
        elseif q.op~="intersect" then return send(a) end
    end,charge,bounded,stats)
    if union and not stop then
        if not started or matched then b=pull() end
        while b~=nil do
            if send(b)==false then break end
            b=pull()
        end
    end
end
walk=function(q,tx,emit,charge,bounded,stats)
    if q.limit==0 then return end
    if q.limit then
        local target,n=emit,0
        emit=function(v)
            n=n+1
            if target(v)==false or n==q.limit then return false end
        end
    end
    if q.budget then
        local outer,n=charge,0
        charge=function()
            n=n+1
            assert(n<=q.budget,"PERSIST.BUDGET")
            outer()
        end
    end
    bounded=bounded or q.budget
    local plan=setIndex(q,bounded)
    if stats and q==stats.root and plan then describe(stats,q,plan) end
    if not q.input then
        if plan then return keyExcept(tx,plan,emit,charge,stats) end
        return merge(q,tx,emit,charge,bounded,stats)
    end
    if stats then stats.indexSeeks=nil end
    local seen,last
    if not q.streaming then seen={} end
    if plan then
        return visitKeys(tx,q.input,plan,function(v)
            if last~=v then last=v return emit(v) end
        end,charge)
    end
    require("persist.query.executor")._visitIn(tx,q.input,function(v)
        scalar(v)
        if seen then seen[v]=true
        elseif last~=v then last=v return emit(v) end
    end,charge,stats and stats.observe)
    if seen then
        for _,v in ipairs(sortedKeys(seen)) do if emit(v)==false then break end end
    end
end
function Set:each(fn)
    local db=check(self)
    callback(fn)
    local n,visited=0,0
    local stats,inputs
    if self.stats then
        -- A stopped merge can leave its right reader suspended. Hold the
        -- counters, not its rows, and fold them after the reader closes.
        inputs={}
        stats={root=self,streaming=self.streaming,indexSeeks=0,primaryFetches=0,decodedBytes=0,
            observe=function(s) inputs[#inputs+1]=s end}
    end
    db:_read(function(tx)
        walk(self,tx,function(v)
            n=n+1
            return fn(v,n)
        end,function() visited=visited+1 end,nil,stats)
    end,true)
    if stats then
        for _,s in ipairs(inputs) do
            stats.primaryFetches=stats.primaryFetches+s.primaryFetches
            stats.decodedBytes=stats.decodedBytes+s.decodedBytes
        end
        stats.root,stats.observe=nil,nil
        if visited>0 then stats.indexOnly=#inputs==0 end
        stats.visited,stats.returned=visited,n
        return n,stats
    end
    return n
end
function Set:toTable()
    local result={}
    local _,stats=self:each(function(v) result[#result+1]=v end)
    return finish(result,stats)
end
Set.toArray=Set.toTable
function Set:count() return self:each(function() end) end
function Set:first()
    local value
    self:each(function(v) value=v return false end)
    return value
end
function Set:any() return self:first()~=nil end
-- Reuse the query's lazy wrappers so a set traversal alone loads no aggregates.
local Q=require("persist.query")
M.reduce,M.all,M.min,M.max,M.sum=Q.reduce,Q.all,Q.min,Q.max,Q.sum
for _,name in ipairs({"union","intersect","except","distinct","reduce","all","min","max","sum"}) do
    Set[name]=M[name]
end
return M
