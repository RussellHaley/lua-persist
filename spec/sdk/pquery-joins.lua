if not arg[4] then package.cpath="./build/?.so;"..package.cpath end
local persist=require("persist")
local provider,path,layout,key=table.unpack(arg)
local opts={provider=provider,layout=layout}
if key then opts.compression,opts.encryption="lz4",{keyFile=key} end
local db=persist.open(path,opts)
local function fails(code,fn)
    local ok,e=pcall(fn)
    assert(not ok and tostring(e):find("PERSIST."..code,1,true),tostring(e))
    assert(not db.reading)
end
local function create(name,slot,fields,indexes,cover)
    local schema={indexes=indexes}
    if layout=="binary" then schema.slot,schema.fields,schema.cover=slot,fields,cover end
    return db:create(name,schema)
end
local contacts=create("contacts",1,{{"city","bytes"}},{"city"})
local accounts=create("accounts",2,{{"enabled","boolean"}},{"enabled"})
local messages=create("messages",3,{{"contactId","integer"},{"accountId","integer"},
    {"timestamp","integer"},{"unread","boolean"}},{"timestamp","contactId"},
    {contactId={"timestamp"}})
local names=create("names",4,{{"name","bytes"}},{"name"})
db:transaction(function()
    for i=42,46 do contacts:insert{id=i,city=i==44 and "Edmonton" or "Calgary"} end
    accounts:insert{id=1,enabled=true}
    accounts:insert{id=2,enabled=false}
    for i,id in ipairs{42,43,42,44,99,42,45,42} do
        messages:insert{id=100+i,contactId=id,accountId=i==6 and 2 or 1,
            timestamp=math.min(100,120-10*i),unread=i~=3 and i~=6 and i~=7}
    end
    names:insert{id="42",name="42"}
    names:insert{id="x",name="x"}
    names:insert{id="x\0y",name="x\0y"}
end)
local city=contacts:where("city","Calgary")
local enabled=accounts:where("enabled",true)
local named=messages:join(city,"contactId")
local ids=named:select(function(m,c)
    assert(m.contactId==c.id and c.city=="Calgary")
    return m.id
end)
assert(table.concat(ids:take(20):toTable(),",")=="101,102,103,106,107,108")
assert(ids:count()==6 and ids:first()==101 and ids:any() and not ids:take(0):any())
assert(ids:sum()==627)
assert(named:explain().joins[1].strategy=="get")
assert(named:map(function()return false end):first()==false)
local missing=messages:leftJoin(city,"contactId"):toArray()
assert(#missing==8 and missing[4].n==2 and not missing[4][2] and missing[5][1].id==105
    and not missing[5][2] and missing[6][2].id==42)
assert(messages:leftJoin(contacts,"contactId"):select(function(m,c)
    return c and c.city or "unknown"
end):toTable()[5]=="unknown")
assert(messages:join(contacts,"absent"):count()==0)
assert(messages:leftJoin(contacts,"absent"):count()==8)
assert(names:join(contacts,"name"):count()==0) -- string "42" is not integer 42
assert(names:join(names,"name"):count()==3 and names:join(names,"name","name"):count()==3)
assert(messages:join(accounts,"unread","enabled"):count()==8)
assert(messages:join(accounts:whereNot("enabled",true),"unread","enabled"):count()==3)
local chain=messages:where("unread",true):join(city,"contactId"):join(enabled,"accountId")
local joined=chain:select(function(m,c,a)
    assert(m.contactId==c.id and a.enabled and a.id==m.accountId)
    return m.id
end)
assert(table.concat(joined:toTable(),",")=="101,102,108")
local unmatched=messages:where("id",105):leftJoin(contacts,"contactId"):join(accounts,"accountId"):first()
assert(unmatched.n==3 and unmatched[1].id==105 and unmatched[2]==nil and unmatched[3].enabled)
assert(messages:where("accountId",enabled):join(city,"contactId"):count()==5)
local active=messages:where("accountId",enabled):whereNot("unread",false)
assert(city:join(active,"id","contactId"):count()==3)
assert(messages:orderByDescending("timestamp"):join(contacts,"contactId"):first()[1].id==102)
local fan=contacts:where("id",42):join(messages,"id","contactId")
assert(fan:explain().joins[1].strategy=="seek")
local function messageId(c,m) return m.id end
assert(table.concat(fan:select(messageId):toTable(),",")=="101,103,106,108")
local output,stats=fan:withStats():requireBounded(3):take(2):toTable()
assert(#output==2 and stats.visited==3 and stats.leftVisited==1 and stats.rightVisited==2
    and stats.returned==2 and stats.probes==1)
output[1][1].city="changed"
assert(output[2][1].city=="Calgary" and contacts:get(42).city=="Calgary")
local mutating=fan:select(function(c,m)
    assert(c.city=="Calgary")
    c.city,m.unread="other",false
    return m.id
end)
assert(mutating:count()==4 and messages:get(101).unread)
local repeated=named:crossJoin(accounts):take(2):toTable()
repeated[1][1].contactId,repeated[1][2].city=0,"other"
assert(repeated[2][1].contactId==42 and repeated[2][2].city=="Calgary")
if layout=="classic" then
    local nested=create("nested",5)
    nested:insert{id=42,data={name="Ada"}}
    local pairs=nested:join(messages,"id","contactId"):take(2):toTable()
    pairs[1][1].data.name="changed"
    assert(pairs[2][1].data.name=="Ada")
end
local read=contacts:where("id",42):join(messages:where("unread",false),"id","contactId")
fails("BUDGET",function() read:requireBounded(2):first() end)
assert(read:requireBounded(3):first()[2].id==103)
assert(fan:requireBounded(5):count()==4)
local product=city:crossJoin(enabled)
assert(product:take(20):count()==4 and product:explain().joins[1].strategy=="nested")
assert(contacts:crossJoin(accounts):count()==10)
assert(city:crossJoin(accounts:where("id",3)):count()==0)
local stopped,s=contacts:crossJoin(accounts):withStats():each(function(pair,id)
    assert(pair[1].id==id and pair[2].id==1)
    return false
end)
assert(stopped==1 and s.visited==2)
fails("BUDGET",function() contacts:crossJoin(accounts):requireBounded(2):take(2):count() end)
fails("BUDGET",function() contacts:where(function()return false end):join(messages,"id","contactId")
    :requireBounded(1):count() end)
fails("PLAN",function() messages:join(contacts:take(1),"contactId") end)
fails("PLAN",function() messages:select("id"):crossJoin(contacts) end)
fails("NO_INDEX",function() contacts:join(messages,"id","accountId") end)
fails("ID",function() messages:join(accounts,"unread"):count() end)
fails("NIL_RESULT",function() named:select(function()end):count() end)
local other=persist.open()
fails("PLAN",function() contacts:crossJoin(other:create("foreign")) end)
other:close()
db.rowPolicy=true
fails("DENIED",function() named:count() end)
db.rowPolicy=nil
fails("BUSY",function() named:each(function() contacts:get(42) end) end)
fails("READ_ONLY",function() messages:join(contacts:where(function() messages:delete(101) end),
    "contactId"):count() end)
fails("YIELD",function() named:select(function()coroutine.yield()end):first() end)
fails("TEST",function() product:each(function()error("PERSIST.TEST")end) end)
fails("ABORTED",function() db:transaction(function()
    contacts:delete(42)
    assert(not pcall(function()named:count()end))
end) end)
assert(named:count()==6)
contacts:delete(42)
assert(named:count()==2 and fan:count()==0)
db:close()
print("PQuery projecting joins passed",provider,layout)
