-- Frozen, single-collection offline replacement. Factories must open the same
-- exclusively owned stores on each call. Only the host can publish a candidate.
local codec=require("persist.codec")
local packed=require("persist.packed")
local marker="!maintenance1"
local M={}
local function check(ok) assert(ok,"PERSIST.VERIFY") end

-- Independent implementation of the ordered scalar representation.
local function scalar(v,binary)
    if type(v)=="boolean" then return v and "t" or "f" end
    if type(v)=="string" then
        if binary then return "s"..v:gsub("%z","\0\255").."\0\0" end
        return "s"..(v:gsub(".",function(c) return ("%02X"):format(c:byte()) end)).."!"
    end
    assert(math.type(v)=="integer" and v>=-2147483647-1 and v<=2147483647,"PERSIST.KEY")
    local bytes=string.pack(">i4",v)
    bytes=string.char(bytes:byte(1)~128)..bytes:sub(2)
    if binary then return "i"..bytes end
    return "i"..(bytes:gsub(".",function(c) return ("%02X"):format(c:byte()) end))
end
local function dense(k)
    if k=="f" then return "\1" end
    if k=="t" then return "\255" end
    if k:sub(1,1)~="i" then return k end
    local a,b,c,d=k:byte(2,5)
    if a<128 then return "\16"..k:sub(2) end
    if a==128 and b==0 and c<16 then
        if c==0 and d<64 then return string.char(17+d) end
        return string.char(81+c,d)
    end
    return "a"..k:sub(2)
end
local function idOf(c,k)
    local suffix=k:sub(#c.prefix+1)
    if c.binary then return packed.id(suffix) end
    if suffix:sub(1,1)=="s" then
        assert(suffix:sub(-1)=="!","PERSIST.KEY")
        local hex=suffix:sub(2,-2)
        assert(#hex%2==0,"PERSIST.KEY")
        return (hex:gsub("%x%x",function(h) return string.char(tonumber(h,16)) end))
    end
    assert(suffix:match("^i%x%x%x%x%x%x%x%x$"),"PERSIST.KEY")
    local bytes=suffix:sub(2):gsub("%x%x",function(h) return string.char(tonumber(h,16)) end)
    return (string.unpack(">i4",string.char(bytes:byte(1)~128)..bytes:sub(2)))
end
local function primary(c,id) return c.prefix..scalar(id,c.binary) end

-- Construct covering payload independently from the writer's cover encoder.
local function coverEncoder(c,field)
    local schema=codec.decode(c.schema)
    local wanted={[field]=true}
    for _,f in ipairs(schema.cover[field]) do wanted[f]=true end
    local fields={}
    for _,def in ipairs(schema.fields) do
        if wanted[def[1]] then fields[#fields+1]=def end
    end
    local version=schema.version
    return function(row,ref)
        local present,bits,parts=0,0,{}
        for i,def in ipairs(fields) do
            local v=row[def[1]]
            if v~=nil then
                present=present | (1<<(i-1))
                if def[2]=="boolean" then
                    if v then bits=bits | (1<<(i-1)) end
                elseif def[2]=="integer" then parts[#parts+1]=string.pack(">i4",v)
                elseif def[2]=="float" then parts[#parts+1]=codec.encodeFloat(v)
                else parts[#parts+1]=string.pack(">s2",v) end
            end
        end
        return string.pack(">s2",ref)..string.pack(">Bi4I2I2",version,1,present,bits)..table.concat(parts)
    end
end

function M._indexEncoder(c,field,spec,prefix)
    local cover=c.cover and c.cover[field] and coverEncoder(c,field)
    return function(row)
        local suffix=scalar(row.id,c.binary)
        local ref=c.binary and suffix or c.prefix..suffix
        if not spec then
            return prefix..scalar(row[field],c.binary)..suffix,cover and cover(row,ref) or ref
        end
        local key=prefix
        for _,part in ipairs(spec.fields) do
            local encoded=scalar(row[part],c.binary)
            key=key..(spec.compact and dense(encoded) or encoded)
        end
        return key..suffix,spec.compact and type(row.id)=="number" and "" or ref
    end
end
M._primaryId=idOf

local function entries(c,row)
    local result={}
    for field in pairs(c.indexes) do
        local tag=c.indexTags and c.indexTags[field] or scalar(field,false)
        local prefix=(c.indexRoutes and c.indexRoutes[field]) or ("x"..c.tag..tag)
        result[#result+1]={M._indexEncoder(c,field,nil,prefix)(row)}
    end
    for _,spec in ipairs(c.compounds or {}) do
        result[#result+1]={M._indexEncoder(c,spec.name,spec,spec.prefix)(row)}
    end
    return result
end
local function idle(db)
    assert(db.provider~="custom" and db.provider~="memory" and db.seek and not db.policy and not db.journal and not db.indexRebuilding
        and not (db.closed or db.writer or db.reading or db.dispatching or db.blocked)
        and #db.queue==0 and not next(db.rules) and not next(db.subs),"PERSIST.MIGRATION")
end
local function close(db)
    if db.env.syncAndClose and (db.provider=="tree" or db.provider=="mapped") then
        local ok=db:syncAndClose()
        assert(ok,"PERSIST.CLOSE")
    else db:close() end
end
-- Always release the current handle before opening the other, including on error.
local function using(open,fn)
    local db,c,storeId=open()
    local result=table.pack(pcall(function()
        idle(db)
        assert(c and c.db==db,"PERSIST.COLLECTION")
        assert(type(storeId)=="string" and #storeId>0 and #storeId<=128,"PERSIST.MIGRATION")
        return fn(db,c,storeId)
    end))
    local ok,err=pcall(close,db)
    if not ok then error(err,0) end
    if not result[1] then error(result[2],0) end
    return table.unpack(result,2,result.n)
end

-- Metadata-only commit. No synthetic row events or reaction work.
local function save(db,state)
    assert(db.revision<2147483647,"PERSIST.REVISION_LIMIT")
    local t=db.env:begin(true)
    local ok,err=pcall(function()
        if db.env.checkKey then db.env:checkKey() end
        t:put(marker,codec.encode(state))
        if db.revision==0 then t:put("format",db.format) end
        t:put("revision",tostring(db.revision+1))
        if db.env.checkKey then db.env:checkKey() end
        t:commit()
    end)
    if not ok then t:abort() error(err,0) end
    db.revision=db.revision+1
end

local function catalog(db,c)
    db:_read(function(t)
        local names=t:cursor("n",false)
        local _,v=names()
        check(not v or v==c.name)
        check(not names())
        local schema=t:get("s"..c.tag)
        check(not schema or schema==c.schema)
        local name=t:get("n"..c.tag)
        check((schema==nil)==(name==nil) and (not name or name==c.name))
        if c.binary then
            local tag=t:get("N"..c.name)
            check((tag==nil)==(schema==nil) and (not tag or tag==c.tag))
        end
    end)
end
-- One step. budget.rows, visits and bytes bound retained rows, point lookups
-- and encoded data. A single row plus its derived entries must fit a step.
-- links(row, phase) must be a trusted bounded, read-only validator.
function M.step(source,target,generation,budget,links)
    assert(type(generation)=="string" and #generation>0 and #generation<=128
        and type(links)=="function","PERSIST.MIGRATION")
    assert(type(budget)=="table" and type(budget.reserve)=="function","PERSIST.BATCH")
    for _,k in ipairs({"rows","visits","bytes"}) do
        assert(math.type(budget[k])=="integer" and budget[k]>0,"PERSIST.BATCH")
    end
    assert(budget.rows<=100,"PERSIST.BATCH")
    local identity=using(source,function(db,c,id)
        return {generation,db.revision,db.format,c.name,c.tag,c.schema,id}
    end)
    local s=using(target,function(db,c,id)
        assert(id~=identity[7],"PERSIST.DESTINATION")
        assert(budget.rows<=db.maxChanges,"PERSIST.BATCH")
        local id=codec.encode({identity,db.format,c.name,c.tag,c.schema,id})
        local raw=db:_read(function(t) return t:get(marker) end)
        if raw then
            local state=codec.decode(raw)
            assert(state.id==id and state.rev==db.revision and state.version==1
                and ({copy=true,primary=true,links=true,extra=true,index=true,verified=true})[state.phase]
                and math.type(state.pass)=="integer" and state.pass>=1 and state.pass<=2
                and math.type(state.count)=="integer" and state.count>=0
                and math.type(state.expected)=="integer" and state.expected>=0
                and math.type(state.ns)=="integer" and state.ns>=1 and state.ns<=7,
                "PERSIST.MIGRATION")
            return state
        end
        assert(db.revision==0,"PERSIST.DESTINATION")
        return {version=1,id=id,rev=0,phase="copy",pass=1,count=0,expected=0,ns=1}
    end)
    local function targetCheck(db,c,id)
        assert(db.revision==s.rev and c.name==identity[4],"PERSIST.MIGRATION")
        check(codec.encode({identity,db.format,c.name,c.tag,c.schema,id})==s.id)
    end
    if s.phase=="verified" then
        return {verified=true,rows=s.count,generation=generation,sourceId=identity[7],
            candidateId=codec.decode(s.id)[6],sourceRevision=identity[2],candidateRevision=s.rev}
    end
    local rows,keys,sizes,used,visits,last={}, {},{},0,0,s.key
    if s.phase=="copy" or s.phase=="primary" or s.phase=="links" then
        using(source,function(db,c,id)
            assert(codec.encode({generation,db.revision,db.format,c.name,c.tag,c.schema,id})==codec.encode(identity),"PERSIST.MIGRATION")
            catalog(db,c)
            db:_read(function(t)
                while #rows<budget.rows do
                    local k,v=t:seek(last or c.prefix,false,last~=nil)
                    if not k or k:sub(1,#c.prefix)~=c.prefix then break end
                    local n=#k+#v
                    assert(n<=budget.bytes and budget.visits>=1,"PERSIST.OVERSIZED")
                    local row=c.decode(v,idOf(c,k)).data
                    check(primary(c,row.id)==k)
                    if used+n>budget.bytes or visits+1>budget.visits then break end
                    rows[#rows+1]=row
                    keys[#keys+1]=k
                    sizes[#sizes+1]=n
                    used,visits,last=used+n,visits+1,k
                end
            end)
        end)
    end
    using(target,function(db,c,id)
        targetCheck(db,c,id)
        assert(budget.reserve(s.phase)==true,"PERSIST.CAPACITY")
        if s.phase=="copy" and #rows>0 then
            local accepted,cost,work=0,0,0
            for i,row in ipairs(rows) do
                local es=entries(c,row)
                local n=sizes[i]+#primary(c,row.id)+#c.encode({data=row,rev=db.revision+1})
                for _,e in ipairs(es) do n=n+#e[1]+#e[2] end
                local v=#es+2
                assert(n<=budget.bytes and v<=budget.visits,"PERSIST.OVERSIZED")
                if cost+n>budget.bytes or work+v>budget.visits then break end
                accepted,cost,work=i,cost+n,work+v
            end
            for i=#rows,accepted+1,-1 do rows[i]=nil end
            visits,used=work,cost
            s.key=keys[accepted]
            s.count=s.count+#rows
            s.rev=s.rev+1
            db:transaction(function()
                for _,row in ipairs(rows) do c:insert(row) end
                db.writer:put(marker,codec.encode(s))
            end)
            return
        elseif s.phase=="primary" and #rows>0 then
            db:_read(function(t)
                local accepted,cost,work=0,0,0
                for j,row in ipairs(rows) do
                    local pk=primary(c,row.id)
                    local raw=t:get(pk)
                    check(raw and codec.encode(c.decode(raw,row.id).data)==codec.encode(row))
                    local es=entries(c,row)
                    local n=sizes[j]+#pk+#raw
                    for _,e in ipairs(es) do n=n+#e[1]+#e[2] end
                    assert(#es+2<=budget.visits and n<=budget.bytes,"PERSIST.OVERSIZED")
                    if cost+n>budget.bytes or work+#es+2>budget.visits then break end
                    for _,e in ipairs(es) do check(t:get(e[1])==e[2]) end
                    accepted,cost,work=j,cost+n,work+#es+1
                    s.expected=s.expected+#es
                    for i,pred in ipairs(c.counts or {}) do
                        s.totals=s.totals or {}
                        local hit=true
                        for k,v in pairs(pred) do if row[k]~=v then hit=false break end end
                        s.totals[i]=(s.totals[i] or 0)+(hit and 1 or 0)
                    end
                end
                visits,used=work,cost
                s.key=keys[accepted]
                s.audited=(s.audited or 0)+accepted
            end)
        elseif s.phase=="links" and #rows>0 then
            local accepted,cost,work=0,0,0
            for i,row in ipairs(rows) do
                if cost+sizes[i]>budget.bytes or work+1>budget.visits then break end
                local ok,v,n=links(row,"links",c,budget.visits-work-1,budget.bytes-cost-sizes[i])
                if ok==nil and v=="budget" and accepted>0 then break end
                check(ok==true)
                v,n=v or 0,n or 0
                assert(math.type(v)=="integer" and v>=0 and math.type(n)=="integer" and n>=0
                    and work+1+v<=budget.visits and cost+sizes[i]+n<=budget.bytes,"PERSIST.OVERSIZED")
                accepted,cost,work=i,cost+sizes[i]+n,work+1+v
            end
            assert(accepted>0,"PERSIST.OVERSIZED")
            visits,used=work,cost
            s.key=keys[accepted]
        elseif s.phase=="links" then
            s.phase,s.key,s.ns,s.scanned="extra",nil,1,0
        elseif s.phase=="copy" then
            s.phase,s.key="primary",nil
            catalog(db,c)
        elseif s.phase=="primary" then
            check((s.audited or 0)==s.count)
            s.phase,s.key="links",nil
        elseif s.phase=="extra" or s.phase=="index" then
            catalog(db,c)
            local prefixes=s.phase=="extra" and {"r"} or {"x","y","z","X","Y","Z"}
            db:_read(function(t)
                while s.ns<=#prefixes do
                    local prefix=prefixes[s.ns]
                    local k,v=t:seek(s.key or prefix,false,s.key~=nil)
                    if not k or k:sub(1,#prefix)~=prefix then s.ns=s.ns+1 s.key=nil
                    else
                        if s.phase=="extra" and k=="revision" then
                            s.key=k
                        else
                        local n=#k+#v
                        assert(n<=budget.bytes,"PERSIST.OVERSIZED")
                        if visits>=budget.visits or used+n>budget.bytes or visits>=budget.rows then break end
                        if s.phase=="index" then check(k:sub(2,1+#c.tag)==c.tag) end
                        if s.phase=="extra" then
                            check(k:sub(1,#c.prefix)==c.prefix)
                            local id=idOf(c,k)
                            check(primary(c,id)==k and c.decode(v,id).data.id==id)
                        end
                        s.scanned=s.scanned+1
                        s.key=k
                        visits,used=visits+1,used+n
                        end
                    end
                end
            end)
            if s.ns>#prefixes then
                if s.phase=="extra" then
                    check(s.scanned==s.count)
                    for i,pred in ipairs(c.counts or {}) do
                        check(require("persist.counts").read(c,i)==((s.totals or {})[i] or 0))
                    end
                    s.phase,s.ns,s.scanned="index",1,0
                else
                    check(s.scanned==s.expected)
                    if s.pass==1 then
                        s.pass,s.phase,s.ns,s.scanned,s.audited,s.expected,s.totals=2,"primary",1,0,0,0,nil
                    else s.phase="verified" end
                end
            end
        end
        s.rev=s.rev+1
        save(db,s)
    end)
    return {verified=false,phase=s.phase,rows=s.count,pass=s.pass,visits=visits,bytes=used}
end
-- Read-only audit with a caller-owned checkpoint. Both stores are reopened
-- for each call. Checkpoints contain no row values. Discard on any error.
function M.audit(source,target,generation,budget,links,checkpoint)
    assert(type(generation)=="string" and #generation>0 and #generation<=128
        and type(links)=="function","PERSIST.MIGRATION")
    assert(type(budget)=="table" and math.type(budget.visits)=="integer" and budget.visits>0
        and math.type(budget.bytes)=="integer" and budget.bytes>0
        and math.type(budget.rows)=="integer" and budget.rows>0 and budget.rows<=100,"PERSIST.BATCH")
    local a=using(source,function(db,c,id)
        return {generation,db.revision,db.format,c.name,c.tag,c.schema,id}
    end)
    local identity=using(target,function(db,c,id)
        assert(id~=a[7],"PERSIST.DESTINATION")
        return codec.encode({a,db.revision,db.format,c.name,c.tag,c.schema,id})
    end)
    local s=checkpoint and codec.copy(checkpoint) or
        {identity=identity,phase="primary",count=0,expected=0,ns=1,scanned=0}
    assert(s.identity==identity,"PERSIST.MIGRATION")
    local row
    if s.phase=="primary" then
        using(source,function(db,c,id)
            assert(codec.encode({generation,db.revision,db.format,c.name,c.tag,c.schema,id})==codec.encode(a),"PERSIST.MIGRATION")
            catalog(db,c)
            db:_read(function(t)
                local k,v=t:seek(s.key or c.prefix,false,s.key~=nil)
                if k and k:sub(1,#c.prefix)==c.prefix then
                    row=c.decode(v,idOf(c,k)).data
                    check(primary(c,row.id)==k)
                    assert(#k+#v<=budget.bytes,"PERSIST.OVERSIZED")
                    s.key=k
                else s.phase,s.key="extra",nil end
            end)
        end)
    end
    using(target,function(db,c,id)
        assert(codec.encode({a,db.revision,db.format,c.name,c.tag,c.schema,id})==identity,"PERSIST.MIGRATION")
        catalog(db,c)
        if row then
            db:_read(function(t)
                local pk=primary(c,row.id)
                local raw=t:get(pk)
                check(raw and codec.encode(c.decode(raw,row.id).data)==codec.encode(row))
                local es=entries(c,row)
                local bytes=#pk+#raw
                for _,e in ipairs(es) do bytes=bytes+#e[1]+#e[2] end
                assert(bytes<=budget.bytes and #es+1<=budget.visits,"PERSIST.OVERSIZED")
                for _,e in ipairs(es) do check(t:get(e[1])==e[2]) end
                local ok,v,n=links(row,"primary",c,budget.visits-#es-1,budget.bytes-bytes)
                check(ok==true)
                v,n=v or 0,n or 0
                assert(math.type(v)=="integer" and v>=0 and math.type(n)=="integer" and n>=0
                    and v<=budget.visits-#es-1 and n<=budget.bytes-bytes,"PERSIST.OVERSIZED")
                s.count=s.count+1
                s.expected=s.expected+#es
                s.totals=s.totals or {}
                for i,pred in ipairs(c.counts or {}) do
                    local hit=true
                    for k,v in pairs(pred) do if row[k]~=v then hit=false break end end
                    s.totals[i]=(s.totals[i] or 0)+(hit and 1 or 0)
                end
            end)
        elseif s.phase=="extra" or s.phase=="index" then
            local prefixes=s.phase=="extra" and {"r"} or {"x","y","z","X","Y","Z"}
            db:_read(function(t)
                local prefix=prefixes[s.ns]
                local k,v=t:seek(s.key or prefix,false,s.key~=nil)
                if k and k:sub(1,#prefix)==prefix then
                    if s.phase=="extra" and k=="revision" then s.key=k return end
                    assert(#k+#v<=budget.bytes,"PERSIST.OVERSIZED")
                    if s.phase=="index" then check(k:sub(2,1+#c.tag)==c.tag) end
                    if s.phase=="extra" then
                        check(k:sub(1,#c.prefix)==c.prefix)
                        local id=idOf(c,k)
                        check(primary(c,id)==k and c.decode(v,id).data.id==id)
                    end
                    s.key=k
                    s.scanned=s.scanned+1
                else s.ns,s.key=s.ns+1,nil end
            end)
            if s.ns>#prefixes then
                if s.phase=="extra" then
                    check(s.scanned==s.count)
                    for i in ipairs(c.counts or {}) do
                        check(require("persist.counts").read(c,i)==((s.totals or {})[i] or 0))
                    end
                    s.phase,s.ns,s.scanned="index",1,0
                else
                    check(s.scanned==s.expected)
                    s.phase="verified"
                end
            end
        end
    end)
    return s.phase=="verified",s
end
return M
