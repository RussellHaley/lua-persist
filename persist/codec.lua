-- Deterministic binary format for Lua 5.4+ including LUA_32BITS.
local M = {}
local pack, unpack = string.pack, string.unpack

local function encode(v, seen, depth)
    assert(depth <= 32, "PERSIST.DEPTH")
    if type(v) == "string" then return "s"..pack(">s4",v) end
    if type(v) == "boolean" then return v and "t" or "f" end
    if type(v) == "number" then
        assert(math.type(v) == "integer" and v >= -2147483647-1 and v <= 2147483647,
               "PERSIST.INTEGER")
        return "i"..pack(">i4",v)
    end
    assert(type(v) == "table" and not getmetatable(v) and not seen[v], "PERSIST.TREE")
    seen[v] = true
    local parts = {}
    for k,x in pairs(v) do
        assert(type(k)=="string" or type(k)=="number","PERSIST.KEY")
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
    if t=="s" then return unpack(">s4",s,i) end
    if t=="t" or t=="f" then return t=="t",i end
    assert(t=="m","PERSIST.FORMAT")
    local n,j = unpack(">I4",s,i)
    local r,k = {}
    for _=1,n do
        k,j = read(s,j,d+1)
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
        local raw=M.encode(v)
        return ("i%02X%02X%02X%02X"):format(raw:byte(2) ~ 128,raw:byte(3,5))
    elseif type(v)=="boolean" then return v and "t" or "f" end
    error("PERSIST.KEY")
end
return M
