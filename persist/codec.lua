-- Deterministic binary format for Lua 5.4+ including LUA_32BITS.
local M = {}
local pack, unpack = string.pack, string.unpack
local narrow = string.packsize("n") < 8

-- Validate dense arrays and field lists without loading the range planner.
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

function M.encodeFloat(v)
    assert(math.type(v)=="float","PERSIST.FLOAT")
    return pack(">d",v)
end

function M.decodeFloat(raw,pos)
    local v,nextPos=unpack(">d",raw,pos)
    if narrow and v==v then
        assert(pack(">d",v)==raw:sub(pos,nextPos-1),"PERSIST.FLOAT_RANGE")
    end
    return v,nextPos
end

function M.sameScalar(a,b)
    if math.type(b)=="float" then
        return math.type(a)=="float" and pack(">d",a)==pack(">d",b)
    end
    return a==b and (type(b)~="number" or math.type(a)=="integer")
end

local function int32(v)
    assert(math.type(v)=="integer" and v>=-2147483647-1 and v<=2147483647,"PERSIST.INTEGER")
    return v
end

local function encode(v, seen, depth)
    assert(depth <= 32, "PERSIST.DEPTH")
    if type(v) == "string" then return "s"..pack(">s4",v) end
    if type(v) == "boolean" then return v and "t" or "f" end
    if type(v) == "number" then
        if math.type(v)=="float" then return "d"..M.encodeFloat(v) end
        return "i"..pack(">i4",int32(v))
    end
    assert(type(v) == "table" and not getmetatable(v) and not seen[v], "PERSIST.TREE")
    seen[v] = true
    local parts = {}
    for k,x in pairs(v) do
        assert(type(k)=="string" or type(k)=="number","PERSIST.KEY")
        if type(k)=="number" then int32(k) end
        parts[#parts+1] = encode(k,seen,depth+1)..encode(x,seen,depth+1)
    end
    table.sort(parts)
    return "m"..pack(">I4",#parts)..table.concat(parts)
end

function M.encode(v) return encode(v,{},0) end

local function read(s,i,d)
    assert(d<=32,"PERSIST.DEPTH")
    local t = s:sub(i,i)
    i = i+1
    if t=="i" then return unpack(">i4",s,i) end
    if t=="d" then return M.decodeFloat(s,i) end
    if t=="s" then return unpack(">s4",s,i) end
    if t=="t" or t=="f" then return t=="t",i end
    assert(t=="m","PERSIST.FORMAT")
    local n,j = unpack(">I4",s,i)
    local r,k = {}
    for _=1,n do
        k,j = read(s,j,d+1)
        assert(type(k)=="string" or math.type(k)=="integer","PERSIST.KEY")
        r[k],j = read(s,j,d+1)
    end
    return r,j
end

function M.decode(s)
    local v,i = read(s,1,0)
    assert(i==#s+1,"PERSIST.FORMAT")
    return v
end

function M.copy(v) return M.decode(M.encode(v)) end

-- Ordered, prefix-free scalar components. Uppercase hex avoids locale-sensitive
-- comparison of arbitrary binary strings on the portable simulator.
function M.key(v)
    if type(v)=="string" then
        return "s"..v:gsub(".",function(c) return ("%02X"):format(c:byte()) end).."!"
    elseif type(v)=="number" then
        local raw=pack(">i4",int32(v))
        return ("i%02X%02X%02X%02X"):format(raw:byte(1) ~ 128,raw:byte(2,4))
    elseif type(v)=="boolean" then return v and "t" or "f" end
    error("PERSIST.KEY")
end
return M
