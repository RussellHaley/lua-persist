-- SDK 0.3. Ordered bounds use unsigned bytes, independent of locale.
local codec=require("persist.codec")
local M={}
local tokens=setmetatable({},{__mode="k"})
function M.array(t,min,max,code)
    assert(type(t)=="table" and not getmetatable(t),code)
    local n=0
    for i in pairs(t) do
        assert(math.type(i)=="integer" and i>=1 and i<=max,code)
        n=n+1
    end
    assert(n>=min and n<=max,code)
    for i=1,n do assert(t[i]~=nil,code) end
    return n
end
function M.names(fields,min,code)
    M.array(fields,min,32,code)
    local seen,out={},{}
    for i,f in ipairs(fields) do
        assert(type(f)=="string" and #f>0 and not seen[f],code)
        seen[f],out[i]=true,f
    end
    return out
end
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
    M.array(opts.indexes,1,254,"PERSIST.INDEX")
    for _,def in ipairs(opts.fields or {}) do defs[def[1]]=def end
    for _,item in ipairs(opts.indexes) do
        local spec=type(item)=="table"
        local name=spec and item.name or item
        assert(type(name)=="string" and #name>0 and name~="id" and not names[name],"PERSIST.INDEX")
        names[name]=true
        if spec then
            for k in pairs(item) do assert(k=="name" or k=="fields" or k=="compact","PERSIST.INDEX") end
            local fields=M.names(item.fields,2,"PERSIST.INDEX")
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
    for i=1,math.min(#a,#b) do
        local x,y=a:byte(i),b:byte(i)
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
local function plan(q)
    local c=q.base or q
    assert(c.db.seek,"PERSIST.PLAN")
    local eq,filters={},q.filters or {}
    for _,f in ipairs(filters) do if f.field then eq[f.field]=f.key end end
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
    local score,dense=-1,false
    local function option(n,prefix,fields,isSecondary,compact)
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
        dense=compact
        for i=1,count do
            local field=fields[i]
            used[i]=field
            local k=eq[field]
            base=base..(dense and field~="id" and M.squeeze(k) or k)
        end
    end
    option("id",c.prefix,{"id"},false)
    for _,f in ipairs(filters) do
        if not order and f.field and c.indexes[f.field] then
            local field=f.field
            option(field,c.indexPrefix..(c.indexTags and c.indexTags[field] or codec.key(field)),{field,"id"},true)
        end
    end
    if order and c.indexes[order] then
        option(order,c.indexPrefix..(c.indexTags and c.indexTags[order] or codec.key(order)),{order,"id"},true)
    end
    for _,spec in ipairs(c.compounds or {}) do
        local fields={table.unpack(spec.fields)}
        fields[#fields+1]="id"
        option(spec.name,spec.prefix,fields,true,spec.compact)
    end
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
    return {lo=lo,hi=hi,compact=dense or false,secondary=secondary,index=name or false,equalityPrefix=used,
        reverse=rev,ordering=sort,range=range and (range.prefix and "prefix" or "between") or false,
        residual=#filters-#used,seek=true,covering=false,limit=q.limit,fusedFirst=false,scan=not name,
        budget=q.budget,fallback=why or false}
end
function M.explain(q)
    local ok,x=pcall(plan,q)
    if not ok then
        return {index=false,reverse=q.order and q.order.rev or false,limit=q.limit,scan=false,
            fusedFirst=false,covering=false,seek=(q.base or q).db.seek,budget=q.budget,
            fallback=tostring(x):match("PERSIST%.[A-Z_]+") or "PERSIST.PLAN",
            ordering={},equalityPrefix={},range=false,residual=#(q.filters or {})}
    end
    x.lo,x.hi,x.secondary=nil,nil,nil
    return x
end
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
local function match(row,filters)
    for _,f in ipairs(filters) do
        if f.fn then
            if not f.fn(row) then return false end
        elseif row[f.field]~=f.value then return false end
    end
    return true
end
local function run(q,fn,page)
    local c=q.base or q
    local db=c.db
    assert(not db.writer,"PERSIST.PLAN")
    local p=plan(q)
    local stats={visited=0,returned=0,primaryFetches=0,decodedBytes=0}
    local anchor=q.anchor
    assert(not anchor or page,"PERSIST.PAGE")
    local backwards=anchor and anchor.before or false
    local reverse=p.reverse~=backwards
    local at=reverse and p.hi or p.lo
    local strict=reverse
    local signature
    if page then
        assert(type(q.projection)~="function","PERSIST.PLAN")
        for _,f in ipairs(q.filters or {}) do assert(not f.fn,"PERSIST.PLAN") end
        signature=codec.encode({order=q.order,ties=q.ties,filters=q.filters,range=q.range,
            projection=q.projection,index=p.index,scope=db.scope})
        if anchor then
            local token=tokens[anchor.token]
            assert(token and token.c==c and token.signature==signature and token.before==backwards,"PERSIST.TOKEN")
            assert(token.rev==db.revision,"PERSIST.STALE")
            at,strict=token.key,true
        end
    end
    local rows,keys,more={},{},false
    local filters=q.filters or {}
    local limit=page and page+1 or q.limit
    db:_read(function(tx)
        while not limit or stats.returned<limit do
            assert(not q.budget or stats.visited<q.budget,"PERSIST.BUDGET")
            local k,v=tx:seek(at,reverse,strict)
            if not k or less(k,p.lo) or not less(k,p.hi) then break end
            at,strict=k,true
            stats.visited=stats.visited+1
            if p.secondary then
                if c.cover and c.cover[p.index] then v=string.unpack(">s2",v) end
                if p.compact and v=="" then
                    v=k:sub(-5)
                    assert(v:byte()==105,"PERSIST.STALE_INDEX")
                end
                k=c.binary and c.prefix..v or v
                v=assert(tx:get(k),"PERSIST.STALE_INDEX")
                stats.primaryFetches=stats.primaryFetches+1
            end
            stats.decodedBytes=stats.decodedBytes+#v
            local id=c.binary and require("persist.packed").id(k:sub(4))
            local row=c.decode(v,id).data
            if match(row,filters) then
                if page and stats.returned==page then more=true break end
                stats.returned=stats.returned+1
                local value=project(row,q.projection)
                if page then
                    rows[#rows+1]=value
                    keys[#keys+1]=at
                elseif fn(value,row.id)==false then break end
            end
        end
    end,true)
    if not page then return stats.returned end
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
            tokens[t]={key=key,c=c,signature=signature,before=before,rev=db.revision}
            return t
        end
    end
    local result={rows=rows,stats=q.stats and stats or nil}
    if (backwards and more) or (not backwards and anchor) then result.previous=issue(keys[1],true) end
    if backwards or more then result.next=issue(keys[#keys],false) end
    return result
end
function M.page(q,n)
    assert(math.type(n)=="integer" and n>0 and n<=128 and not q.limit,"PERSIST.PAGE")
    return run(q,nil,n)
end
function M.visit(q,fn) return run(q,fn) end
return M
