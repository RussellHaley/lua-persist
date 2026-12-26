-- Versioned queue payloads. Keys and the rule manifest remain unchanged.
local M={}
local pack,unpack=string.pack,string.unpack
local ops={"insert","update","delete"}
local codes={insert=1,update=2,delete=3}
function M.chain(c)
    return "C1"..pack(">i4i4i4i4",c.root,c.pending,c.jobs,c.writes)
end
function M.job(j)
    local parts={}
    for name in pairs(j.path) do parts[#parts+1]=pack(">s2",name) end
    table.sort(parts)
    assert(#parts==j.depth,"PERSIST.JOURNAL")
    parts[#parts+1]=pack(">I2",#j.items)
    for _,x in ipairs(j.items) do
        local op=codes[x.operation]
        parts[#parts+1]=type(x.id)=="string" and pack(">Bs2",op+3,x.id)
            or pack(">Bi4",op,x.id)
    end
    return "Q1"..pack(">i4i4I2s2",j.root,j.revision,j.depth,j.name)..table.concat(parts)
end
local function parse(s,kind)
    assert(s:sub(1,2)==kind.."1")
    local j,p={}
    if kind=="C" then
        j.root,j.pending,j.jobs,j.writes,p=unpack(">i4i4i4i4",s,3)
        assert(j.pending>0 and j.jobs>=j.pending and j.writes>=0)
    else
        j.root,j.revision,j.depth,j.name,p=unpack(">i4i4I2s2",s,3)
        j.path,j.items={},{}
        assert(j.revision>=j.root and j.depth>0 and j.depth*2<=#s-p+1)
        for _=1,j.depth do
            local name
            name,p=unpack(">s2",s,p)
            assert(not j.path[name])
            j.path[name]=true
        end
        assert(j.path[j.name])
        local n
        n,p=unpack(">I2",s,p)
        assert(n>0 and n*3<=#s-p+1)
        for i=1,n do
            local op,id=s:byte(p)
            assert(op>=1 and op<=6)
            id,p=unpack(op>3 and ">s2" or ">i4",s,p+1)
            j.items[i]={operation=ops[(op-1)%3+1],id=id}
        end
    end
    assert(j.root>0 and p==#s+1)
    return j
end
function M.decode(s,kind)
    local ok,j=pcall(parse,s,kind)
    assert(ok,"PERSIST.JOURNAL")
    return j
end
return M
