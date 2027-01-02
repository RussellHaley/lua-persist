-- Projecting joins keep one reader and one row per input, never a result
-- buffer for either input. A chained key always comes from the first row.
local Q=require("persist.query")
local executor=require("persist.query.executor")
local copyTree=require("persist.codec").copy
local J={}
J.__index=J

-- Compact rows are flat. Copy their scalars without serializing a second
-- record and preserve isolation for nested fields in general Lua records.
local function copy(row)
    local out={}
    for k,v in next,row do out[k]=type(v)=="table" and copyTree(v) or v end
    return out
end

local function input(q,db)
    assert(type(q)=="table","PERSIST.PLAN")
    local c=q.base or q
    assert((q==c or getmetatable(q)==Q) and c.db==db and db.collections[c.name]==c
        and not q.projection and not q.anchor,"PERSIST.PLAN")
    assert(not db.policy and not db.privateCollections and not db.rowPolicy and
        not db.sensitiveGC and not db.env.checkKey,"PERSIST.DENIED")
    return c
end

local function derive(q,k,v)
    local n={db=q.db,left=q.left,steps=q.steps,limit=q.limit,projection=q.projection,
        budget=q.budget,stats=q.stats}
    n[k]=v
    return setmetatable(n,J)
end
local function append(q,right,kind,field,key)
    local joined=getmetatable(q)==J
    local left=joined and q.left or q
    local db=left.db
    input(left,db)
    local c=input(right,db)
    assert(not joined or not (q.projection or q.limit),"PERSIST.PLAN")
    if kind~="crossJoin" then
        if key==nil then key="id" end
        assert(type(field)=="string" and #field>0 and type(key)=="string" and #key>0,"PERSIST.KEY")
        assert(not (right.limit or right.order or right.range or right.budget),"PERSIST.PLAN")
        assert(key=="id" or c.indexes[key],"PERSIST.NO_INDEX")
    end
    local steps=joined and {table.unpack(q.steps)} or {}
    steps[#steps+1]={right=right,kind=kind,field=field,key=key}
    if joined then return derive(q,"steps",steps) end
    return setmetatable({db=db,left=left,steps=steps,stats=left.stats},J)
end
function J:join(right,field,key) return append(self,right,"join",field,key) end
function J:leftJoin(right,field,key) return append(self,right,"leftJoin",field,key) end
function J:crossJoin(right) return append(self,right,"crossJoin") end
function J:select(fn)
    assert(type(fn)=="function","PERSIST.PROJECTION")
    return derive(self,"projection",fn)
end
J.map=J.select
function J:take(n)
    assert(math.type(n)=="integer" and n>=0,"PERSIST.PLAN")
    return derive(self,"limit",math.min(self.limit or n,n))
end
function J:requireBounded(n)
    assert(math.type(n)=="integer" and n>0,"PERSIST.BUDGET")
    return derive(self,"budget",n)
end
function J:withStats() return derive(self,"stats",true) end
function J:explain()
    local list={}
    for i,step in ipairs(self.steps) do
        local c=input(step.right,self.db)
        list[i]={kind=step.kind,collection=c.name,localField=step.field,index=step.key or false,
            strategy=not step.key and "nested" or step.key=="id" and "get" or "seek"}
    end
    return {left=self.left:explain(),joins=list,limit=self.limit,budget=self.budget}
end

-- Prepare active index routes and relationship caches inside the reader.
local function prepare(q)
    local probes,reused={},0
    for i,step in ipairs(q.steps) do
        local c=input(step.right,q.db)
        local key=step.key
        if key~="id" then reused=i end
        if key then
            assert(key=="id" or c.indexes[key],"PERSIST.NO_INDEX")
            probes[i]={c=c,match=executor._joinMatcher(step.right),
                prefix=key=="id" and c.prefix or c:_secondary(key),
                cover=c.cover and c.cover[key]}
        end
    end
    return probes,reused
end

-- The portable cursor builds a sorted list of every matching key. Read
-- from the committed directory instead so even take(1) stays bounded.
local function group(tx,prefix,provider)
    if provider~="memory" and provider~="file" then return tx:cursor(prefix,false) end
    local at,strict=prefix,false
    return function()
        local k,v=tx:seek(at,false,strict)
        if not k or k:sub(1,#prefix)~=prefix then return end
        at,strict=k,true
        return k,v
    end
end
local function run(q,fn)
    local db=q.db
    input(q.left,db)
    if db.writer then db.failed=true; error("PERSIST.PLAN") end
    local stats={visited=0,leftVisited=0,rightVisited=0,returned=0,probes=0,
        primaryFetches=0,decodedBytes=0,relatedProbes=0,relatedCacheHits=0,physicalBytes=false}
    local function charge()
        assert(not q.budget or stats.visited<q.budget,"PERSIST.BUDGET")
        stats.visited=stats.visited+1
        stats.rightVisited=stats.rightVisited+1
    end
    local function leftCharge()
        assert(not q.budget or stats.visited<q.budget,"PERSIST.BUDGET")
        stats.visited=stats.visited+1
        stats.leftVisited=stats.leftVisited+1
    end
    db:_read(function(tx)
        local probes,reused=prepare(q)
        if q.limit==0 then return end
        local rows,depth={},#q.steps+1
        local function visit(source,callback,cost)
            local _,s=executor._visitIn(tx,source:withStats(),callback,cost)
            stats.primaryFetches=stats.primaryFetches+s.primaryFetches
            stats.decodedBytes=stats.decodedBytes+s.decodedBytes
            stats.relatedProbes=stats.relatedProbes+(s.relatedProbes or 0)
            stats.relatedCacheHits=stats.relatedCacheHits+(s.relatedCacheHits or 0)
        end
        local function emit()
            stats.returned=stats.returned+1
            if fn or q.projection then
                -- Only rows before a fan-out can appear in another result.
                -- A chain of primary lookups needs no extra row copies.
                local id,args=rows[1].id,rows
                if reused>0 or not q.projection then
                    args={n=depth}
                    for i=1,depth do
                        local row=rows[i]
                        args[i]=row and i<=reused and copy(row) or row
                    end
                end
                local result=args
                if q.projection then result=q.projection(table.unpack(args,1,depth)) end
                assert(result~=nil,"PERSIST.NIL_RESULT")
                if fn and fn(result,id)==false then return false end
            end
            return stats.returned~=q.limit
        end
        local function expand(i)
            local step=q.steps[i]
            if not step then return emit() end
            local matched,more=false,true
            local function pair(row)
                matched=true
                rows[i+1]=row
                more=expand(i+1)
                return more
            end
            if not step.key then
                visit(step.right,pair,charge)
                return more
            end
            local value=rows[1][step.field]
            if value~=nil then
                local probe=probes[i]
                local c=probe.c
                local point=step.key=="id"
                assert(not point or type(value)~="boolean","PERSIST.ID")
                local prefix=probe.prefix..c.key(value)
                assert(#prefix<=256,"PERSIST.KEY_LIMIT")
                stats.probes=stats.probes+1
                local cursor=not point and group(tx,prefix,db.provider)
                repeat
                    local raw,id
                    if point then
                        raw,id=tx:get(prefix),value
                        if not raw then break end
                        charge()
                    else
                        local k,ref=cursor()
                        if not k then break end
                        charge()
                        if probe.cover then ref=string.unpack(">s2",ref) end
                        if c.binary then id=require("persist.packed").id(ref) end
                        raw=assert(tx:get(c.binary and c.prefix..ref or ref),"PERSIST.STALE_INDEX")
                    end
                    stats.primaryFetches=stats.primaryFetches+1
                    stats.decodedBytes=stats.decodedBytes+#raw
                    local row=c.read and c.read(raw,id) or c.decode(raw,id).data
                    assert(row[step.key]==value,"PERSIST.STALE_INDEX")
                    if not probe.match or probe.match(row,tx,stats) then pair(row) end
                until point or not more
            end
            if not matched and step.kind=="leftJoin" then pair(nil) end
            return more
        end
        visit(q.left,function(row)
            rows[1]=row
            return expand(1)
        end,leftCharge)
    end,true)
    if q.stats then return stats.returned,stats end
    return stats.returned
end
function J:each(fn)
    assert(type(fn)=="function","PERSIST.VISITOR_REQUIRED")
    return run(self,fn)
end
function J:toTable()
    local result={}
    local _,stats=run(self,function(v) result[#result+1]=v end)
    if stats then return result,stats end
    return result
end
J.toArray=J.toTable
function J:first() return self:take(1):toTable()[1] end
function J:count() return run(self) end
function J:any() return self:take(1):count()==1 end
J.sum,J.min,J.max,J.all,J.reduce=Q.sum,Q.min,Q.max,Q.all,Q.reduce
J.countBy,J.groupBy=Q.countBy,Q.groupBy
return J
