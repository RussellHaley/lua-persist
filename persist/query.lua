local codec=require("persist.codec")
local Q={}
-- Collection metadata and existing predicates are shared. Only the small
-- query options travel through a chain. No mutable statement is retained.
Q.__index=function(q,k)
    if k=="db" or k=="name" then return q.base[k] end
    return Q[k]
end
local empty={}
local function derive(q,field,value)
    local n={base=q.base or q,[field]=value}
    if q.base then
        if field~="filters" and q.filters then n.filters=q.filters end
        if field~="order" and q.order then n.order=q.order end
        if field~="projection" and q.projection then n.projection=q.projection end
        if field~="limit" and q.limit then n.limit=q.limit end
        if field~="indexed" and q.indexed then n.indexed=true end
    end
    if q.extra then
        for _,k in ipairs({"budget","stats","range","ties","anchor","extendedFilters"}) do
            if k~=field and not (k=="ties" and field=="order") then n[k]=q[k] end
        end
        n.extra=true
    end
    return setmetatable(n,Q)
end

local function extra(q,k,v)
    local n=derive(q,k,v)
    n.extra=true
    return n
end
local function extended(q)
    return q.extra or type(q.projection)=="table"
end
local function advanced(q)
    return extended(q) or (q.base or q).compounds
end
local function tie(q,f,rev)
    assert(q.order and type(f)=="string","PERSIST.PLAN")
    local v={table.unpack(q.ties or empty)}
    v[#v+1]={field=f,rev=rev}
    return extra(q,"ties",v)
end
function Q:thenBy(f) return tie(self,f,false) end
function Q:thenByDescending(f) return tie(self,f,true) end
function Q:startsWith(f,s)
    assert(not self.range and type(f)=="string" and type(s)=="string","PERSIST.RANGE")
    return extra(self,"range",{field=f,prefix=s})
end
function Q:between(f,a,b,opts)
    assert(not self.range,"PERSIST.RANGE")
    return extra(self,"range",require("persist.query.planner").bounds(self.base or self,f,a,b,opts))
end
function Q:requireBounded(n)
    assert(math.type(n)=="integer" and n>0,"PERSIST.BUDGET")
    return extra(self,"budget",n)
end
function Q:withStats() return extra(self,"stats",true) end
function Q:after(t) assert(not self.anchor and t,"PERSIST.TOKEN") return extra(self,"anchor",{token=t,before=false}) end
function Q:before(t) assert(not self.anchor and t,"PERSIST.TOKEN") return extra(self,"anchor",{token=t,before=true}) end
function Q:page(n,opts)
    local q=self
    if opts~=nil then
        assert(type(opts)=="table" and not getmetatable(opts),"PERSIST.PAGE")
        for k in pairs(opts) do assert(k=="maxCandidates","PERSIST.PAGE") end
        local max=opts.maxCandidates
        assert(math.type(max)=="integer" and max>0,"PERSIST.PAGE")
        q=extra(self,"maxCandidates",max)
    end
    return require("persist.query.pagination").page(q,n)
end

-- Store only declarative data in filters. Page signatures must never serialize
-- handles, closures, transaction state or a previous request's decision cache.
local function predicate(self,field,value,right,negative)
    local c=self.base or self
    local f
    if right~=nil or (type(value)=="table" and type(field)~="function") then
        local db=c.db
        assert(not db.policy and not db.privateCollections and not db.sensitiveGC,"PERSIST.DENIED")
        assert(type(value)=="table" and (getmetatable(value)==Q or
            getmetatable(value)==getmetatable(c)),"PERSIST.KEY")
        local other=value.base or value
        assert(other.db==db and db.collections[other.name]==other,"PERSIST.PLAN")
        assert(type(field)=="string" and #field>0 and (right==nil or
            (type(right)=="string" and #right>0)),"PERSIST.KEY")
        assert(not (value.extra or value.order or value.limit or value.projection),"PERSIST.PLAN")
        for _,item in ipairs(value.filters or empty) do
            assert(type(item.field)=="string" and item.key,"PERSIST.PLAN")
        end
        f={related=other.name,localField=field,right=right or "id",conditions=value.filters}
    elseif type(field)=="function" then f={fn=field}
    elseif negative then
        assert(type(field)=="string" and #field>0,"PERSIST.KEY")
        c.key(value)
        f={unequal=field,value=value}
    else
        f={field=field,value=value,key=c.key(value)}
    end
    if negative then f.negative=true end
    local filters
    if self.filters then
        filters={table.unpack(self.filters)}
        filters[#filters+1]=f
    else filters={f} end
    local q=derive(self,"filters",filters)
    if negative or f.related then q.extra,q.extendedFilters=true,true end
    return q
end
function Q:where(field,value,right)
    -- A collection with one scalar equality has no query options to copy.
    -- Construct the same immutable filter used by the general planner.
    if right==nil and type(field)=="string" and type(value)~="table" and not self.base then
        local filter={field=field,value=value,key=self.key(value)}
        return setmetatable({base=self,filters={filter}},Q)
    end
    return predicate(self,field,value,right,false)
end
function Q:whereNot(field,value,right) return predicate(self,field,value,right,true) end
Q.filter=Q.where
function Q:_withFilters(filters) return derive(self,"filters",filters) end
function Q:select(f)
    if type(f)=="table" then f=codec.names(f,1,"PERSIST.PROJECTION")
    else assert(type(f)=="function" or type(f)=="string") end
    return derive(self,"projection",f)
end
Q.map=Q.select
function Q:orderBy(field) return derive(self,"order",{field=field}) end
function Q:orderByDescending(field) return derive(self,"order",{field=field,rev=true}) end
function Q:take(n)
    assert(math.type(n)=="integer" and n>=0)
    return derive(self,"limit",math.min(n,self.limit or n))
end
function Q:requireIndex()
    -- Pre-size the common filtered query. Keep derived options on other chains.
    if self.filters and not (self.extra or self.order or self.projection or self.limit) then
        return setmetatable({base=self.base,filters=self.filters,indexed=true},Q)
    end
    return derive(self,"indexed",true)
end

-- Preserve the first usable index for callback queries. For pure
-- equalities, an exact primary key wins regardless of clause order.
local function equalityIndex(c,filters)
    local first,id,callback
    for _,f in ipairs(filters or empty) do
        if f.fn then callback=true
        elseif f.field=="id" then
            id=id or f
            first=first or f
        elseif not first and c.indexes[f.field] then first=f end
    end
    local f=not callback and id or first
    if not f then return c.prefix end
    local prefix=f.field=="id" and c.prefix or c:_secondary(f.field)
    return prefix..f.key,f.field
end
Q._equalityIndex=equalityIndex

-- Only a plain exact ID can use get. Protected providers may authorize
-- equality cursors independently of point reads or use opaque addresses.
local function primaryFilter(c,q)
    local db=c.db
    if not q.filters or q.order or q.range or q.anchor or db.policy or db.privateCollections
        or db.writer or type(q.projection)=="function" then return end
    local id
    for _,f in ipairs(q.filters) do
        if f.fn then return end
        if f.field=="id" then
            if id then return end -- retain the planner's duplicate-key semantics
            id=f
        end
    end
    return id
end
Q._primaryFilter=primaryFilter

-- Fixing one equality component leaves the secondary keys sorted by ID.
-- Preserve observable traversal (including failed predicate visits) when
-- callbacks, authorization or a candidate budget are involved.
function Q:_idOrderFilter(q)
    local db=self.db
    if not q.filters or q.budget or q.maxCandidates or q.extendedFilters or
        db.policy or db.privateCollections or db.rowPolicy or db.writer or
        db.sensitiveGC or db.env.checkKey then return end
    -- A flag often matches most of a collection. In the absence of
    -- selectivity statistics a second lookup per row can cost more.
    local candidate
    for _,f in ipairs(q.filters) do
        if not f.key or f.field=="id" then return end
        if not candidate and type(f.value)~="boolean" and self.indexes[f.field] then candidate=f end
    end
    if candidate then
        local prefix=self:_secondary(candidate.field)
        local length=#prefix+#candidate.key
        local r=q.range
        if r then
            length=length+(r.prefix and #self.key(r.prefix) or math.max(#r.low,#r.high))
        end
        if length<=256 then return candidate,prefix end
    end
end

local function plan(q,sample)
    local c=q.base or q
    local prefix=c.prefix
    local index
    if q.order then
        index=q.order.field
        if index=="id" then
            local f,base=c:_idOrderFilter(q)
            if f then prefix,index=base..f.key,f.field end
        else
            if sample and type(index)=="string" and not c.indexes[index] then sample.missing=true end
            assert(c.indexes[index],"PERSIST.NO_ORDER_INDEX")
            prefix=c:_secondary(index)
        end
    else
        prefix,index=equalityIndex(c,q.filters)
    end
    if sample and q.indexed and not index then sample.missing=true end
    assert(not q.indexed or index,"PERSIST.NO_INDEX")
    return prefix,index,q.order and q.order.rev or false
end

local function coverage(c,index,projection)
    local spec=c.cover and c.cover[index]
    if not spec then return nil,false end
    return spec,spec.full or (type(projection)=="string" and spec.names[projection]==true)
end
local function equality(q,c)
    local f=q.filters and #q.filters==1 and q.filters[1]
    return f and not q.order and f.field and c.indexes[f.field]
        and (q.projection==nil or type(q.projection)=="string")
end
local function nativeIndex(c)
    return not c.indexRoutes or c.db.env.indexRoutes
end
local function fast(q,c)
    return not c.db.policy and c.read and c.db.env.lookup and not c.db.writer
        and nativeIndex(c) and equality(q,c)
end

local function explain(self)
    local c=self.base or self
    if advanced(self) then
        return require("persist.query.planner").explain(self,
            not extended(self) and self.limit~=0 and not not fast(self,c))
    end
    local _,index,reverse=plan(self)
    local fixed=index and (not self.order or self.order.field~=index)
    local _,covered=coverage(c,index,self.projection)
    return {index=index or false,reverse=reverse,limit=self.limit,scan=not index,
        seek=c.db.seek,equalityPrefix=fixed and {index} or {},
        ordering=self.order and {self.order.field} or {},range=false,
        residual=#(self.filters or empty)-(fixed and 1 or 0),
        fallback=not index and "primary traversal" or false,budget=false,
        fusedFirst=not not fast(self,c) and self.limit~=0,
        covering=covered and (not self.filters or not not equality(self,c)) or false}
end

-- Feed one detached value at a time. Only a terminal operation opens a reader.
local function visit(self,sample,fn,rawSnapshot)
    if advanced(self) then return require("persist.query.executor").visit(self,fn,sample) end
    local c=self.base or self
    local prefix,index,reverse=plan(self,sample)
    if sample then
        sample.index=index
        sample.equalityCount=index and (not self.order or self.order.field~=index) and 1 or 0
        sample.visited,sample.returned=0,0
    end
    if c.db.policy then
        local op=self.order and "order" or (index and "equality" or "scan")
        c.db.policy.query(c,self,index,op,reverse)
    end
    local spec,covered=coverage(c,index,self.projection)
    if self.filters and not equality(self,c) then covered=false end
    return c.db:_read(function(tx)
        local point=index=="id" and primaryFilter(c,self)
        local nextRow
        if not point then nextRow=tx:cursor(prefix,reverse)
        elseif sample then sample.path="point" end
        local emitted=0
        while not self.limit or emitted<self.limit do
            local k,v
            if point then
                k,v=prefix,tx:get(prefix)
                if not v then break end
            else
                k,v=nextRow()
                if not k then break end
            end
            if sample then sample.visited=sample.visited+1 end
            if index and index~="id" then
                local ref=v
                if spec then
                    local pos
                    ref,pos=string.unpack(">s2",v)
                    if covered then v=v:sub(pos) end
                end
                k=c.binary and c.prefix..ref or ref
                if c.db.rowPolicy then c.db.policy.resource(c,k,self) end
                if not covered then v=assert(tx:get(k),"PERSIST.STALE_INDEX") end
            elseif c.db.rowPolicy then c.db.policy.resource(c,k,self) end
            local keyId=c.binary and require("persist.packed").id(k:sub(4))
            local read=covered and spec.read or c.read
            local decode=covered and spec.decode or c.decode
            local scalar=read and type(self.projection)=="string" and not self.filters
            local row,id
            if rawSnapshot and not self.filters and read then
                -- Validate the entire value without constructing a row.
                id=read(v,keyId,"id")
                row=id
            elseif scalar then id=keyId
            else
                row=read and read(v,keyId) or decode(v,keyId).data
                id=row.id
            end
            local match=true
            for _,f in ipairs(self.filters or empty) do
                if f.fn then match=f.fn(row)
                else match=row[f.field]==f.value end
                if not match then break end
            end
            if match then
                local result=row
                local p=self.projection
                if scalar then result=read(v,id,p)
                elseif type(p)=="string" then result=row[p]
                elseif p then result=p(row) end
                assert(result~=nil,"PERSIST.NIL_RESULT")
                emitted=emitted+1
                if rawSnapshot then fn(result,id,v)
                elseif fn(result,id)==false then break end
            end
            if point then break end
        end
        if sample then sample.returned=emitted end
        return emitted
    end,not rawSnapshot)
end
function Q:_visit(fn,rawSnapshot)
    local tuner=self.db.tuner
    if tuner then return tuner:_query(self,"cursor",self.limit,visit,fn,rawSnapshot) end
    return visit(self,nil,fn,rawSnapshot)
end
function Q:each(fn)
    assert(type(fn)=="function","PERSIST.VISITOR_REQUIRED")
    return self:_visit(fn)
end
local function readWindow(_,q,c,prefix,reverse,spec,covered)
    return c.db.env:window(prefix,reverse,q.limit,covered and spec.read or c.read,
        q.projection,spec~=nil,covered)
end
local function window(self,sample,c)
    local prefix,index,reverse=plan(self,sample)
    if sample then sample.index=index end
    local spec,covered=coverage(c,index,self.projection)
    local rows=c.db:_read(readWindow,false,self,c,prefix,reverse,spec,covered)
    if sample then sample.returned=#rows end
    return rows
end
function Q:toTable()
    local c=self.base or self
    if not c.db.policy and not extended(self) and c.read and c.db.env.window and (not c.cover or c.db.env.lookup) and not c.db.writer and self.limit and (self.limit<=128 or (c.db.env.largeWindows and self.limit<=2147483647))
        and nativeIndex(c) and not self.filters and self.order and self.order.field~="id"
        and (not c.compounds or c.indexes[self.order.field])
        and (not self.projection or type(self.projection)=="string") then
        local tuner=c.db.tuner
        if tuner then return tuner:_query(self,"window",self.limit,window,c) end
        return window(self,nil,c)
    end
    if advanced(self) then return require("persist.query.executor").toTable(self) end
    local rows={}
    local _,stats=self:_visit(function(r) rows[#rows+1]=r end)
    if stats then return rows,stats end
    return rows
end
Q.toArray=Q.toTable
local function readIndex(_,c,prefix,spec,covered,projection)
    return c.db.env:lookup(prefix,covered and spec.read or c.read,projection,spec~=nil,covered)
end
local function lookup(self,sample,c)
    local f=self.filters[1]
    local index=f.field
    if sample then sample.index,sample.equalityCount=index,1 end
    local prefix=c:_secondary(index)..f.key
    local spec,covered=coverage(c,index,self.projection)
    local row=c.db:_read(readIndex,false,c,prefix,spec,covered,self.projection)
    if sample then sample.returned=row~=nil and 1 or 0 end
    return row
end
-- A declarative first() needs neither a derived take(1) query nor a
-- result array. C:get keeps the normal reader lifetime and row decoder.
local function firstPoint(q,sample,c,f)
    local row=c:get(f.value)
    if sample then
        sample.index,sample.equalityCount="id",1
        sample.visited,sample.returned=row and 1 or 0,0
    end
    if not row then return nil end
    for _,filter in ipairs(q.filters) do
        if row[filter.field]~=filter.value then return nil end
    end
    if sample then sample.returned=1 end
    if not q.projection then return row end
    local value=row[q.projection]
    assert(value~=nil,"PERSIST.NIL_RESULT")
    return value
end
function Q:first()
    local c=self.base or self
    if not extended(self) and self.limit~=0 and fast(self,c) then
        local tuner=c.db.tuner
        if tuner then return tuner:_query(self,"lookup",1,lookup,c) end
        return lookup(self,nil,c)
    end
    if self.filters and self.limit~=0 and not advanced(self) then
        local f=primaryFilter(c,self)
        -- Boolean filter keys are legal but cannot be record IDs.
        if f and type(f.value)~="boolean" then
            local tuner=c.db.tuner
            if tuner then return tuner:_query(self,"point",1,firstPoint,c,f) end
            return firstPoint(self,nil,c,f)
        end
    end
    return self:take(1):toTable()[1]
end
function Q:explain()
    local plan=explain(self)
    if (self.base or self).counts and not self.db.policy then plan.countSlot=require("persist.counts").slot(self) or false end
    return plan
end
local function readCount(_,sample,counts,c,i)
    local n=counts.read(c,i)
    if sample then sample.returned=n end
    return n
end
function Q:count()
    local c=self.base or self
    if c.counts and not c.db.policy then
        local counts=require("persist.counts")
        local i=counts.slot(self)
        if i then
            local tuner=c.db.tuner
            if tuner then return tuner:_query(self,"countSlot",nil,readCount,counts,c,i) end
            return counts.read(c,i)
        end
    end
    local db=c.db
    if self.extendedFilters and db.seek and not db.writer and not db.policy and not db.privateCollections
            and not (self.limit or self.projection or self.order or self.range or self.anchor or self.budget) then
        local eligible=false
        for _,filter in ipairs(self.filters) do
            if filter.fn then
                eligible=false
                break
            end
            if filter.related and filter.right=="id" and db.collections[filter.related].binary then
                eligible=true
            end
        end
        if eligible then return require("persist.query.executor").count(self) end
    end
    return self:_visit(function() end)
end
function Q:any() return self:take(1):count()==1 end
function Q:subscribe(fn,opts)
    assert(not self.extendedFilters,"PERSIST.PLAN")
    return self.db:_subscribe(self,fn,opts or {})
end
function Q:stream(fn,opts)
    assert(not self.extendedFilters,"PERSIST.PLAN")
    return self.db:_stream(self,fn,opts or {})
end
function Q:_snapshot(max,previous)
    local c=self.base or self
    local raw=c.flat and not self.projection and not advanced(self)
    -- A predicate may mutate its detached row. Preserve its observable value.
    for _,f in ipairs(self.filters or empty) do if f.fn then raw=false end end
    local rows={ids={},compact=raw}
    local _,stats=self:_visit(function(v,id,bytes)
        local i=#rows+1
        assert(i<=max,"PERSIST.WINDOW_LIMIT")
        rows.ids[i]=id
        local value=bytes or codec.encode(v)
        if previous and previous.ids[i]==id and previous[i]==value then
            value=previous[i]
        end
        rows[i]=value
    end,raw)
    return rows,stats
end
-- Keep the optional executors unloaded for ordinary queries. The caller's
-- collection or immutable query supplies the base and its access policy.
local function delegate(module,names)
    for _,name in ipairs(names) do
        Q[name]=function(self,...) return require(module)[name](self,...) end
    end
end
delegate("persist.query.joins",{"join","leftJoin","crossJoin"})
delegate("persist.query.aggregate",{"sum","min","max","all","reduce"})
delegate("persist.query.groups",{"countBy","groupBy","eachCountBy"})
delegate("persist.query.sets",{"distinct","union","intersect","except"})
return Q
