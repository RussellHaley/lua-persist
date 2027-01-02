-- Rebuild with the original insertion schedule and one change to the indexes.
local persist=require("persist")
local source,path,key,variant=table.unpack(arg)
local db=persist.open(path,{provider="tree",layout="binary",compression="lz4",
    encryption={keyFile=key},cachePages=32,dirtyPages=32})
local function insert(name,schema,convert)
    local c=db:create(name,schema)
    local file <close> = assert(io.open(source.."/"..name..".tsv"))
    local rows={}
    local function flush()
        c:insertMany(#rows,function(i,r)
            for k,v in pairs(rows[i]) do r[k]=v end
        end)
        rows={}
    end
    for line in file:lines() do
        local fields={}
        for v in line:gmatch("[^\t]+") do fields[#fields+1]=v end
        rows[#rows+1]=convert(table.unpack(fields))
        if #rows==500 then flush() end
    end
    if #rows>0 then flush() end
end
insert("accounts",{slot=1,fields={{"enabled","boolean"}}},
    function(i,v) return {id=tonumber(i),enabled=v=="1"} end)
insert("contacts",{slot=2,indexes={"city"},fields={{"city","bytes"}}},
    function(i,v) return {id=tonumber(i),city=v} end)
local schema={slot=3,indexes={"timestamp","contactId","unread",
    {name="contactUnread",fields={"contactId","unread"},compact=true}},
    fields={{"contactId","integer"},{"accountId","integer"},{"timestamp","integer"},
        {"unread","boolean"},{"body","bytes"}}}
if variant=="cover" then schema.cover={timestamp={"unread","contactId","accountId"}}
elseif variant=="compound" then
    table.insert(schema.indexes,{name="unreadTime",fields={"unread","timestamp"},compact=true})
else assert(variant=="plain") end
insert("messages",schema,function(i,c,a,t,u,b)
    return {id=tonumber(i),contactId=tonumber(c),accountId=tonumber(a),
        timestamp=tonumber(t),unread=u=="1",body=b}
end)
assert(db:syncAndClose())
