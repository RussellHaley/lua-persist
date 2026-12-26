-- Legacy providers authorize plans. A row-aware provider must expose canonical
-- SDK keys so the resource can be checked before a secondary fetch.
local codec=require("persist.codec")
local M={}
local function deny(db)
    if db.writer then db.failed=true end
    if db.binding then db.binding.denied=true end
    error("PERSIST.DENIED",0)
end
local function valid(db,phase)
    if db.retiring then return false end
    local guard=db.guard
    if guard:authority()~=db.authority or db.retiring then return false end
    if db.binding and db.binding.denied then return false end
    if db.binding and guard.valid then
        local b=db.binding
        if guard:valid(b.token,phase)~=true then return false end
    end
    return not db.retiring
end
function M.live(db,phase)
    local ok,yes=pcall(valid,db,phase)
    if not ok or not yes then deny(db) end
end
function M.check(c,op,index,fields,q,reverse,row,id,mutation,phase)
    local db=c.db
    M.live(db,"authorize")
    local request={collection=c.name,schema=c.schema,operation=op,index=index or "id",
        fields=fields,reverse=reverse or false,budget=q and q.budget,
        projection=q and q.projection,range=q and q.range and q.range.field,
        filters={},scope=db.scope,id=id,mutation=mutation,phase=phase}
    if row then
        request.types={}
        for _,name in ipairs(fields) do
            local v=row[name]
            request.types[name]=math.type(v) or type(v)
        end
    end
    for i,f in ipairs(q and q.filters or {}) do request.filters[i]=f.field or false end
    local ok,yes=pcall(db.guard.authorize,db.guard,request,db.binding and db.binding.token)
    if not ok or yes~=true then deny(db) end
    M.live(db,"authorized")
end
function M.indexes(c,op,row,id,mode)
    for f in pairs(c.indexes) do M.check(c,op,f,{f},nil,nil,row,id,mode) end
    for _,spec in ipairs(c.compounds or {}) do M.check(c,op,spec.name,spec.fields,nil,nil,row,id,mode) end
end
function M.point(c,id,q)
    M.check(c,"point",nil,nil,q,nil,nil,id)
end
function M.mutation(c,id,mode,data,old,phase)
    local fields={}
    for k,v in pairs(data or {}) do
        if not old or old[k]==nil or codec.encode(old[k])~=codec.encode(v) then
            fields[#fields+1]=k
        end
    end
    for k in pairs(old or {}) do
        if not data or data[k]==nil then fields[#fields+1]=k end
    end
    M.check(c,"write",nil,fields,nil,nil,nil,id,mode,phase)
end
function M.query(c,q,index,op,rev)
    local fields={index or "id"}
    for _,spec in ipairs(c.compounds or {}) do
        if spec.name==index then fields=spec.fields end
    end
    M.check(c,op,index,fields,q,rev)
    -- Private ordered reads authorize their actual output fields per row.
    if not (c.db.privateCollections and q.privateOrdered) then
        M.check(c,"project",index,fields,q,rev)
    end
    M.check(c,"iterate",index,fields,q,rev)
    if index and index~="id" then M.check(c,"fetch","id",nil,q,rev) end
    if c.db.rowPolicy then
        for _,f in ipairs(q.filters or {}) do
            if f.field=="id" then M.point(c,f.value,q) end
        end
    end
end
function M.resource(c,k,q)
    assert(k:sub(1,#c.prefix)==c.prefix,"PERSIST.PLAN")
    local s=k:sub(#c.prefix+1)
    local id
    if c.binary then id=require("persist.packed").id(s)
    elseif s:sub(1,1)=="i" then
        local first=assert(tonumber(s:sub(2,3),16))
        id=string.unpack(">i4",string.char(first~128)..(s:sub(4):gsub("..",function(x)
            return string.char(tonumber(x,16))
        end)))
    else
        id=s:sub(2,-2):gsub("..",function(x) return string.char(tonumber(x,16)) end)
    end
    assert(c.key(id)==s,"PERSIST.PLAN")
    M.point(c,id,q)
    if q and q.privateOrdered and c.db.privateCollections then
        local config=assert(c.db.privateCollections[c.name],"PERSIST.DENIED")
        M.check(c,"project",q.order.field,{table.unpack(config.fields)},q,q.order.rev,nil,id)
    end
    return id
end
return M
