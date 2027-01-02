-- PQuery index selection, ordered bounds and native window eligibility.
local codec=require("persist.codec")
local M={}
-- Order preserving, prefix-free format for binary compound components.
-- Keep the final primary ID in its original encoding for direct lookup.
function M.squeeze(key)
    if key=="f" then return "\1" end
    if key=="t" then return "\255" end
    if key:byte(1)~=105 then return key end
    local a,b,c,d=key:byte(2,5)
    if a<128 then return "\16"..key:sub(2) end
    if a==128 and b==0 then
        if c==0 and d<64 then return string.char(17+d) end
        if c<16 then return string.char(81+c,d) end
    end
    return "a"..key:sub(2)
end
function M.indexes(opts,binary)
    local names,result,defs={},{},{}
    codec.array(opts.indexes,1,254,"PERSIST.INDEX")
    for _,def in ipairs(opts.fields or {}) do defs[def[1]]=def end
    for _,item in ipairs(opts.indexes) do
        local spec=type(item)=="table"
        local name=spec and item.name or item
        assert(type(name)=="string" and #name>0 and name~="id" and not names[name],"PERSIST.INDEX")
        names[name]=true
        if spec then
            for k in pairs(item) do assert(k=="name" or k=="fields" or k=="compact","PERSIST.INDEX") end
            local fields=codec.names(item.fields,2,"PERSIST.INDEX")
            for _,f in ipairs(fields) do
                assert(f~="id" and (not opts.fields or (defs[f] and not defs[f][3])),"PERSIST.INDEX")
            end
            assert(item.compact==nil or (binary and item.compact==true),"PERSIST.INDEX")
            result[#result+1]={name=name,fields=fields,compact=item.compact}
        end
    end
    return result
end
local function less(a,b)
    -- Compare unsigned big-endian words before the tail. math.ult keeps
    -- the sign boundary ordered on both 32-bit and 64-bit Lua.
    local n,i=math.min(#a,#b),1
    while i+3<=n do
        local x,y=string.unpack(">i4",a,i),string.unpack(">i4",b,i)
        if x~=y then return math.ult(x,y) end
        i=i+4
    end
    for j=i,n do
        local x,y=a:byte(j),b:byte(j)
        if x~=y then return x<y end
    end
    return #a<#b
end
local function successor(s)
    for i=#s,1,-1 do
        local b=s:byte(i)
        if b<255 then return s:sub(1,i-1)..string.char(b+1) end
    end
    error("PERSIST.RANGE")
end
function M.bounds(c,field,a,b,opts)
    assert(type(field)=="string" and type(a)==type(b) and
        (type(a)=="string" or math.type(a)=="integer"),"PERSIST.RANGE")
    opts=opts or {}
    assert(type(opts)=="table","PERSIST.RANGE")
    for k,v in pairs(opts) do
        assert((k=="includeLow" or k=="includeHigh") and type(v)=="boolean","PERSIST.RANGE")
    end
    local low,high=c.key(a),c.key(b)
    assert(not less(high,low),"PERSIST.RANGE")
    return {field=field,low=low,high=high,includeLow=opts.includeLow~=false,includeHigh=opts.includeHigh~=false}
end
M.less,M.successor=less,successor
local function covered(c,index,q)
    local spec=c.cover and c.cover[index]
    if not spec then return false end
    if spec.full then return true end
    for _,f in ipairs(q.filters or {}) do
        if not spec.names[f.field or f.localField or f.unequal] then return false end
    end
    local proj=q.projection
    if type(proj)=="string" and spec.names[proj] then return true end
    if type(proj)=="table" then
        local all=true
        for _,field in ipairs(proj) do if not spec.names[field] then all=false break end end
        if all then return true end
    end
    -- All predicates are covered. Delay an uncovered projection until
    -- the row qualifies. Never change callback or scoped read behavior.
    local db=c.db
    return false,q.range and q.extendedFilters and type(proj)~="function"
        and not db.policy and not db.privateCollections and not db.writer or nil
end
function M.prepare(q,p,sample)
    if q.extendedFilters then
        for _,f in ipairs(q.filters) do
            if f.related then return require("persist.query.relations").prepare(q,p,sample) end
        end
    end
end

function M.plan(q,sample)
    local c=q.base or q
    if not c.db.seek then
        assert(not q.range and not q.order and not q.ties and not q.anchor and not c.compounds,
            "PERSIST.PLAN")
        local prefix,index=c:_equalityIndex(q.filters)
        if sample and q.indexed and not index then sample.missing=true end
        assert(index or not q.indexed,"PERSIST.NO_INDEX")
        return {lo=prefix or c.prefix,secondary=index and index~="id",index=index or false,
            equalityPrefix=index and {index} or {},reverse=false,ordering={},range=false,
            residual=#(q.filters or {})-(index and 1 or 0),seek=false,covering=covered(c,index,q),limit=q.limit,
            fusedFirst=false,scan=not index,budget=q.budget,fallback="cursor"}
    end
    local eq,filters,callback={},q.filters or {},false
    for _,f in ipairs(filters) do
        if f.field then eq[f.field]=f.key elseif f.fn then callback=true end
    end
    local range=q.range
    local order=q.order and q.order.field or (range and range.field)
    local rev=q.order and q.order.rev or false
    local sort={}
    if order then sort[1]=order end
    for _,v in ipairs(q.ties or {}) do
        assert(v.rev==rev and order and sort[#sort]~="id","PERSIST.PLAN")
        sort[#sort+1]=v.field
    end
    if range then assert(order==range.field,"PERSIST.PLAN") end
    if order and sort[#sort]~="id" then sort[#sort+1]="id" end
    local name,base,used,secondary=nil,c.prefix,{},false
    local score,dense,compound=-1,false,nil
    local function option(n,prefix,fields,isSecondary,spec)
        local count=0
        if order then
            count=#fields-#sort
            if count<0 then return end
            for i,v in ipairs(sort) do if v~=fields[count+i] then return end end
            for i=1,count do if not eq[fields[i]] then return end end
        else
            while count<#fields and eq[fields[count+1]] do count=count+1 end
            -- Preserve ID order when no explicit ordering is selected.
            if count==0 or count<#fields-1 then return end
        end
        if count<=score then return end
        score,name,base,used,secondary=count,n,prefix,{},isSecondary
        compound=spec
        dense=spec and spec.compact
        for i=1,count do
            local field=fields[i]
            used[i]=field
            local k=eq[field]
            base=base..(dense and field~="id" and M.squeeze(k) or k)
        end
    end
    option("id",c.prefix,{"id"},false)
    -- An implicit trailing ID can give a secondary index a longer
    -- equality prefix without narrowing the exact primary lookup.
    if order or callback or not eq.id then
        for _,f in ipairs(filters) do
            if not order and f.field and c.indexes[f.field] then
                local field=f.field
                option(field,c:_secondary(field),{field,"id"},true)
            end
        end
        if order and c.indexes[order] then
            option(order,c:_secondary(order),{order,"id"},true)
        end
        for _,spec in ipairs(c.compounds or {}) do
            local fields={table.unpack(spec.fields)}
            fields[#fields+1]="id"
            option(spec.name,spec.prefix,fields,true,spec)
        end
        -- A matching compound already has a longer equality prefix.
        if score==0 and order=="id" and q.order then
            local f,prefix=c:_idOrderFilter(q)
            if f then
                name,base,secondary=f.field,prefix..f.key,true
                used[1]=f.field
            end
        end
    end
    if sample and not name and (order or q.indexed) then sample.missing=true end
    assert(not order or name,"PERSIST.PLAN")
    assert(not q.indexed or name,"PERSIST.NO_INDEX")
    local lo,hi=base,successor(base)
    if range then
        if range.prefix then
            local encoded=c.key(range.prefix)
            lo=base..encoded:sub(1,c.binary and -3 or -2)
            hi=successor(lo)
        else
            local low,high=range.low,range.high
            if dense and range.field~="id" then low,high=M.squeeze(low),M.squeeze(high) end
            lo,hi=base..low,base..high
            if not range.includeLow then lo=successor(lo) end
            if range.includeHigh then hi=successor(hi) end
        end
    end
    assert(#lo<=256 and #hi<=256,"PERSIST.KEY_LIMIT")
    local why
    if not name then why="primary traversal" end
    local covering,deferred=covered(c,name,q)
    return {lo=lo,hi=hi,compact=dense or false,compound=compound,secondary=secondary,index=name or false,equalityPrefix=used,
        reverse=rev,ordering=sort,range=range and (range.prefix and "prefix" or "between") or false,
        residual=#filters-#used,seek=true,covering=covering,deferredPrimary=deferred,limit=q.limit,fusedFirst=false,scan=not name,
        budget=q.budget,fallback=why or false}
end
function M.nativeWindow(c,q,p)
    local db=c.db
    -- One extra equality after the index prefix. Keep callbacks, related
    -- queries and protected reads on their existing paths.
    if not p.compound then return false end
    if p.residual~=0 then
        if p.residual~=1 or type(q.projection)~="string" or #q.filters>2
            or db.rowPolicy or db.sensitiveGC or db.env.checkKey then return false end
        for _,f in ipairs(q.filters) do if type(f.field)~="string" then return false end end
    end
    return (q.order or q.range) and not q.anchor
        and c.read and db.env.compoundWindow and not db.policy and not db.privateCollections and not db.writer
        and (q.projection==nil or type(q.projection)=="string")
end
-- A dense three-field index contains both equality keys, the ordering
-- key and the primary ID. Trust its maintained entries for this narrow
-- projection only. Detecting dangling entries requires an integrity scan.
function M.indexOnlyWindow(c,q,p)
    local db,spec=c.db,p.compound
    if not db.env.indexOnlyWindow or not spec or not spec.compact or #spec.fields~=3
        or not q.limit or q.limit<1 or q.limit>128
        or q.projection~="id" or p.residual~=0 or not q.filters or #q.filters~=2
        or #p.equalityPrefix~=2 or not q.order or q.order.field~=spec.fields[3]
        or q.ties or q.anchor or db.policy or db.privateCollections or db.rowPolicy
        or db.sensitiveGC or db.writer or db.env.checkKey then return false end
    local first,second=false,false
    for i=1,2 do
        local f=q.filters[i]
        if not f.key or f.negative or f.fn or f.related then return false end
        if f.field==spec.fields[1] and not first then first=true
        elseif f.field==spec.fields[2] and not second then second=true
        else return false end
    end
    return first and second and p.equalityPrefix[1]==spec.fields[1]
        and p.equalityPrefix[2]==spec.fields[2]
end
function M.explain(q,fusedFirst)
    local ok,x=pcall(function()
        local p=M.plan(q)
        M.prepare(q,p)
        return p
    end)
    if not ok then
        return {index=false,reverse=q.order and q.order.rev or false,limit=q.limit,scan=false,
            fusedFirst=false,covering=false,seek=(q.base or q).db.seek,budget=q.budget,
            fallback=tostring(x):match("PERSIST%.[A-Z_]+") or "PERSIST.PLAN",
            ordering={},equalityPrefix={},range=false,residual=#(q.filters or {})}
    end
    x.fusedFirst=fusedFirst or (q.limit~=0 and not not M.nativeWindow(q.base or q,q,x))
    x.indexOnly=not not (x.fusedFirst and M.indexOnlyWindow(q.base or q,q,x))
    x.lo,x.hi,x.secondary,x.compound=nil,nil,nil,nil
    return x
end
return M
