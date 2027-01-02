-- Scalar validation, ordering and index-key readers shared by the optional
-- aggregates, grouped queries and sets. No executor is loaded here.
local function check(q)
    local db=q.db
    assert(type(db)=="table" and db.env and db.collections,"PERSIST.PLAN")
    assert(not db.policy and not db.privateCollections and not db.rowPolicy
        and not db.sensitiveGC and not db.env.checkKey,"PERSIST.DENIED")
    assert(not db.writer and not q.anchor,"PERSIST.PLAN")
    return db
end
local function finish(result,stats)
    if stats then return result,stats end
    return result
end
local function fieldName(field)
    assert(type(field)=="string" and #field>0,"PERSIST.FIELD")
end
local function callback(fn)
    assert(type(fn)=="function","PERSIST.VISITOR_REQUIRED")
end
local function scalar(v)
    assert(v~=nil,"PERSIST.NIL_RESULT")
    local kind=type(v)
    if kind=="number" then
        assert(v==v and v~=math.huge and v~=-math.huge,"PERSIST.NUMBER")
    else
        assert(kind=="string" or kind=="boolean","PERSIST.KEY")
    end
    return v
end
-- Same key order in classic and binary stores. Compare bytes independently
-- of the host locale, including embedded NULs and high-bit characters.
local function less(a,b)
    if a==b then return false end
    if a==false or b==true then return true end
    if b==false or a==true then return false end
    if type(a)=="number" then return type(b)=="string" or a<b end
    if type(b)=="number" then return false end
    for i=1,math.min(#a,#b) do
        local x,y=a:byte(i),b:byte(i)
        if x~=y then return x<y end
    end
    return #a<#b
end
local function value(v,field)
    if field then
        assert(type(v)=="table","PERSIST.PROJECTION")
        v=v[field]
    end
    return scalar(v)
end

-- Reordering is safe only for an unconstrained traversal with no callbacks.
-- A limit, for example, must still select the original input rows.
local function ordered(q,field)
    if type(field)~="string" or type(q.projection)=="function" then return q,false end
    local point
    for _,f in ipairs(q.filters or {}) do
        if f.fn then return q,false end
        if f.field=="id" then point=true end
    end
    if q.order then return q,q.order.field==field and not q.order.rev end
    if q.range then return q,q.range.field==field end
    -- Keep exact ID probes on the primary path. Zero or one row is sorted.
    if point then return q,true end
    -- An implicit sort must never supply the index the caller required
    -- of the original query. Let its ordinary plan admit or reject it.
    if q.indexed then return q,false end
    local c=q.base or q
    if not q.limit and not q.budget and c.db.seek and (field=="id" or c.indexes[field]) then
        return q:orderBy(field),true
    end
    return q,false
end
-- Required compact fields let us interpret maintained index keys directly.
-- Cache types only. A rebuild may have changed the active index prefixes.
local function keyIndex(q,field)
    local c=q.base or q
    if not c.binary or not c.flat or not c.db.seek or not c.indexes[field]
        or not q.order or q.order.field~=field or q.order.rev
        or q.limit or q.budget or q.range or q.ties or q.anchor
        or (q.projection and q.projection~=field)
        or c.db.collections[c.name]~=c then return end
    local f=q.filters and q.filters[1]
    if f and (#q.filters~=1 or not f.key or type(f.value)~="boolean" or not c.compounds) then return end
    if not c.groupTypes then
        local types={}
        for _,def in ipairs(require("persist.codec").decode(c.schema).fields) do
            if (def[2]=="integer" and c.indexes[def[1]]) or (def[2]=="boolean" and c.compounds) then
                types[def[1]]=def[2]
            end
        end
        c.groupTypes=types
    end
    if c.groupTypes[field]~="integer" then return end
    if not f then return {index=field,field=field,prefix=c:_secondary(field)} end
    if c.groupTypes[f.field]~="boolean" then return end
    for _,spec in ipairs(c.compounds) do
        local fields=spec.fields
        if #fields==2 and fields[1]==field and fields[2]==f.field then
            return {index=spec.name,field=field,prefix=spec.prefix,compact=spec.compact,
                flag=f.value,tag=(spec.squeeze and spec.squeeze(f.key) or f.key):byte()}
        end
    end
end

-- Inverse of planner.squeeze for integer components. The next component
-- starts at the returned byte offset, independently of the primary ID type.
local function integerKey(k,i,compact)
    local tag=k:byte(i)
    if compact then
        if tag>=17 and tag<=80 then return tag-17,i+1 end
        if tag>=81 and tag<=96 then return (tag-81)*256+k:byte(i+1),i+2 end
        assert(tag==16 or tag==97,"PERSIST.STALE_INDEX")
    else assert(tag==105,"PERSIST.STALE_INDEX") end
    return string.unpack(">i4",k,i+1) ~ (-2147483647-1),i+5
end

local function visitKeys(tx,q,plan,emit,charge,all)
    local prefix,compact,tag=plan.prefix,plan.compact,plan.tag
    local offset=#prefix+1
    local provider=q.db.provider
    -- Memory and file cursors would build an array of matching keys.
    local cursor=provider~="memory" and provider~="file" and tx:cursor(prefix,false)
    local k,strict=prefix,false
    while true do
        if cursor then k=cursor()
        else
            k=tx:seek(k,false,strict)
            strict=true
            if k and k:sub(1,offset-1)~=prefix then break end
        end
        if not k then break end
        charge()
        local v,pos=integerKey(k,offset,compact)
        local match=not tag or k:byte(pos)==tag
        if (match or all) and emit(v,match)==false then break end
    end
end

local function sortedKeys(keys)
    local list={}
    for k in pairs(keys) do list[#list+1]=k end
    table.sort(list,less)
    return list
end

return {
    check=check,finish=finish,fieldName=fieldName,callback=callback,
    scalar=scalar,less=less,value=value,sortedKeys=sortedKeys,
    ordered=ordered,keyIndex=keyIndex,integerKey=integerKey,visitKeys=visitKeys,
}
