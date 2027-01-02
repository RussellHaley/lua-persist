-- The schema descriptor and TSV exports are generated from one logical fixture.
local source,path,key=table.unpack(arg)
local persist=require("persist")
local db=persist.open(path,{provider="tree",layout="binary",compression="lz4",
    encryption={keyFile=key},cachePages=32,dirtyPages=32})
local function split(s)
    local v={}
    for x in s:gmatch("[^\t]+") do v[#v+1]=x end
    return v
end
for line in io.lines(source.."/schema.tsv") do
    local spec=split(line)
    local name,slot=spec[1],tonumber(spec[2])
    local schema={slot=slot,fields={},indexes={}}
    for i=3,#spec do
        local k,t=spec[i]:match("^([%w_]+):(%w+)$")
        if k then
            schema.fields[#schema.fields+1]={k,t}
        elseif spec[i]:find(",") then
            local parts={}
            for x in spec[i]:gmatch("[^,]+") do parts[#parts+1]=x end
            local index=table.remove(parts,1)
            table.insert(schema.indexes,{name=index,fields=parts,compact=true})
        else table.insert(schema.indexes,spec[i]) end
    end
    local c=db:create(name,schema)
    local batch={}
    local function flush()
        if #batch==0 then return end
        c:insertMany(#batch,function(i,r)
            local v=batch[i]
            r.id=assert(tonumber(v[1]))
            for j,f in ipairs(schema.fields) do
                local x=v[j+1]
                if f[2]=="integer" then x=assert(tonumber(x))
                elseif f[2]=="boolean" then assert(x=="0" or x=="1") x=x=="1" end
                r[f[1]]=x
            end
        end)
        batch={}
    end
    local total=0
    for row in io.lines(source.."/"..name..".tsv") do
        batch[#batch+1]=split(row)
        total=total+1
        if #batch==250 then flush() end
    end
    flush()
    assert(c:count()==total)
    print(name,total)
end
assert(db:syncAndClose())
