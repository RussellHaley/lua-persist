-- Schema-directed values and bytewise, prefix-free ordered keys for format 3.
-- The ID is stored once, in the primary key. Nulls use a presence mask.
local codec=require("persist.codec")
local pack,unpack=string.pack,string.unpack
local M={}
local function int(v)
    assert(math.type(v)=="integer" and v>=-2147483647-1 and v<=2147483647,"PERSIST.INTEGER")
    return v
end
function M.key(v)
    if type(v)=="number" then
        return pack(">Bi4",105,int(v) ~ (-2147483647-1))
    elseif type(v)=="string" then
        return "s"..v:gsub("%z","\0\255").."\0\0"
    elseif type(v)=="boolean" then return v and "t" or "f" end
    error("PERSIST.KEY")
end
function M.id(k,offset)
    offset=offset or 1
    local tag=k:byte(offset)
    if tag==105 and #k==offset+4 then
        return unpack(">i4",k,offset+1) ~ (-2147483647-1)
    end
    assert(tag==115 and k:sub(-2)=="\0\0","PERSIST.KEY")
    local text=k:sub(offset+1,-3):gsub("\0\255","\0")
    assert(M.key(text)==k:sub(offset),"PERSIST.KEY")
    return text
end

local function array(t)
    assert(type(t)=="table","PERSIST.FIELDS")
    local n=0
    for k in pairs(t) do
        assert(math.type(k)=="integer" and k>0 and k<=#t,"PERSIST.FIELDS")
        n=n+1
    end
    assert(n==#t,"PERSIST.FIELDS")
end
local function compact(fields,version,indexes,env,cover)
    array(fields)
    assert(#fields>=1 and #fields<=16,"PERSIST.FIELDS")
    local allowed={id=true}
    local mask,hasFloat=0,false
    for i,def in ipairs(fields) do
        array(def)
        local name,kind=def[1],def[2]
        assert(type(name)=="string" and name~="" and not allowed[name] and (def[3]==nil or def[3]=="optional") and #def<=3 and
            (kind=="integer" or kind=="bytes" or kind=="boolean" or kind=="float"),"PERSIST.FIELD")
        assert(not indexes[name] or not def[3],"PERSIST.OPTIONAL_INDEX")
        if kind=="float" then
            assert(not indexes[name],"PERSIST.FLOAT_INDEX")
            hasFloat=true
        end
        -- The native updater can patch a numbered slot without touching indexes.
        allowed[name]=indexes[name] and true or i
        if kind=="boolean" then mask=mask | (1<<(i-1)) end
    end
    for field in pairs(indexes) do assert(allowed[field],"PERSIST.INDEX") end
    if env.compact and (not hasFloat or env.compactFloat) then
        local names,types={},{}
        for i,f in ipairs(fields) do
            names[i]=f[1]
            local code=({boolean=98,integer=105,bytes=115,float=100})[f[2]]
            types[i]=string.char(code+(f[3] and 128 or 0))
        end
        -- Only numbered slots may bypass staging. Cover payloads can include
        -- optional fields and floats, so do this after key validation.
        if cover then
            assert(type(cover)=="table","PERSIST.COVER")
            for _,extra in pairs(cover) do
                array(extra)
                for _,field in ipairs(extra) do
                    if allowed[field] then allowed[field]=true end
                end
            end
        end
        local write,read=env.compact(table.concat(types),names,version,allowed)
        return write,function(raw,id)
            local data,rev=read(raw,id)
            return {data=data,rev=rev}
        end,read
    end
    local function encode(row)
        local data=row.data
        assert(type(data)=="table" and not getmetatable(data),"PERSIST.TREE")
        for name in pairs(data) do assert(allowed[name],"PERSIST.UNKNOWN_FIELD") end
        local present,bits=0,0
        local parts={""}
        for i,def in ipairs(fields) do
            local v=data[def[1]]
            if v==nil then assert(def[3]=="optional","PERSIST.REQUIRED")
            else
                local bit=1<<(i-1)
                present=present | bit
                if def[2]=="boolean" then
                    assert(type(v)=="boolean","PERSIST.BOOLEAN")
                    if v then bits=bits | bit end
                elseif def[2]=="integer" then parts[#parts+1]=pack(">i4",int(v))
                elseif def[2]=="float" then parts[#parts+1]=codec.encodeFloat(v)
                else
                    assert(type(v)=="string" and #v<=65535,"PERSIST.BYTES")
                    parts[#parts+1]=pack(">s2",v)
                end
            end
        end
        parts[1]=pack(">Bi4I2I2",version,int(row.rev),present,bits)
        return table.concat(parts)
    end
    local function decode(raw,id)
        local v,rev,present,bits,pos=unpack(">Bi4I2I2",raw)
        assert(v==version and rev>0 and present>>#fields==0 and
            bits & ~(mask & present)==0,"PERSIST.FORMAT")
        local data={id=id}
        for i,def in ipairs(fields) do
            local bit=1<<(i-1)
            if present & bit==0 then assert(def[3]=="optional","PERSIST.REQUIRED")
            elseif def[2]=="boolean" then data[def[1]]=bits & bit~=0
            elseif def[2]=="float" then data[def[1]],pos=codec.decodeFloat(raw,pos)
            else data[def[1]],pos=unpack(def[2]=="integer" and ">i4" or ">s2",raw,pos) end
        end
        assert(pos==#raw+1,"PERSIST.FORMAT")
        return {rev=rev,data=data}
    end
    return encode,decode
end

-- A covered value contains a length-prefixed primary ID and a compact
-- snapshot of requested fields. It has no independent record revision.
local function covers(spec,fields,indexes,tags,version,env)
    assert(type(spec)=="table" and next(spec),"PERSIST.COVER")
    local byName,byTag={},{}
    for index,extra in pairs(spec) do
        assert(indexes[index],"PERSIST.COVER_INDEX")
        array(extra)
        local names={id=true,[index]=true}
        for _,name in ipairs(extra) do
            assert(type(name)=="string" and not names[name],"PERSIST.COVER_FIELD")
            names[name]=true
        end
        local defs={}
        for _,f in ipairs(fields) do
            if names[f[1]] then defs[#defs+1]=f end
        end
        assert(#defs==#extra+1,"PERSIST.COVER_FIELD")
        local encode,decode,read=compact(defs,version,{},env)
        local full=#defs==#fields
        local function value(row,key)
            local projected=row
            if not full then
                projected={}
                for _,f in ipairs(defs) do projected[f[1]]=row[f[1]] end
            end
            return pack(">s2",key)..encode({data=projected,rev=1})
        end
        local function changed(a,b)
            for _,f in ipairs(defs) do
                if not codec.sameScalar(a[f[1]],b[f[1]]) then return true end
            end
            return false
        end
        local cover={names=names,full=full,value=value,changed=changed,read=read,decode=decode}
        byName[index],byTag[tags[index]]=cover,cover
    end
    return byName,byTag
end

-- Persist a stable numeric namespace and the complete schema before use.
function M.configure(db,name,opts,indexes,compounds,counts)
    local slot=opts.slot
    assert(math.type(slot)=="integer" and slot>0 and slot<=65535,"PERSIST.SLOT")
    local tag=pack(">I2",slot)
    local fields=codec.copy(opts.fields or {})
    local version=opts.version or 1
    assert(math.type(version)=="integer" and version>=1 and version<=255,"PERSIST.VERSION")
    local kind=opts.codec or "compact"
    local encode,decode,read
    local cover,coverTags,spec
    if opts.cover~=nil then
        assert(kind=="compact","PERSIST.COVER_CODEC")
        spec=codec.copy(opts.cover)
    end
    if kind=="compact" then
        local keyFields=indexes
        if compounds then
            keyFields={}
            for field in pairs(indexes) do keyFields[field]=true end
            for _,spec in ipairs(compounds) do
                for _,field in ipairs(spec.fields) do keyFields[field]=true end
            end
        end
        encode,decode,read=compact(fields,version,keyFields,db.env,spec)
    elseif kind=="legacy" then encode,decode=codec.encode,codec.decode
    else encode,decode=require("persist.interchange").new(kind) end
    local sorted,tags={},{}
    for field in pairs(indexes) do sorted[#sorted+1]=field end
    table.sort(sorted)
    assert(#sorted<=254,"PERSIST.INDEX")
    for i,field in ipairs(sorted) do tags[field]=string.char(i) end
    if opts.cover~=nil then
        cover,coverTags=covers(spec,fields,indexes,tags,version,db.env)
    end
    local schema=codec.encode({name=name,version=version,codec=kind,indexes=indexes,fields=fields,cover=spec,compoundV1=compounds,countsV1=counts})
    assert(not db.slots[slot] or db.slots[slot]==name,"PERSIST.SLOT")
    return {tag=tag,schema=schema,key=M.key,indexTags=tags,encode=encode,decode=decode,
        slot=slot,binary=true,flat=kind=="compact",read=read,cover=cover,coverTags=coverTags}
end
return M
