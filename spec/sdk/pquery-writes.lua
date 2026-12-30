-- Query-first and write-first examples share one deterministic database.
if not arg[4] then package.cpath="./build/?.so;"..package.cpath end
local persist=require("persist")
local provider,path,layout=table.unpack(arg)
local opts={provider=provider,layout=layout}
if arg[4] then opts.encryption={keyFile=arg[4]} opts.compression="lz4" end
local function fails(code,fn)
    local ok,err=pcall(fn)
    assert(not ok and tostring(err):find(code,1,true),code.." expected, got "..tostring(err))
end
local db=persist.open(path,opts)
local function create(name,slot,fields,indexes)
    local schema={indexes=indexes}
    if layout=="binary" then schema.slot,schema.fields=slot,fields end
    return db:create(name,schema)
end
local contacts=create("contacts",1,{{"city","bytes"},{"label","bytes","optional"}},{"city"})
local accounts=create("accounts",2,{{"enabled","boolean"}})
local messages=create("messages",3,{{"contactId","integer"},{"accountId","integer"},
    {"unread","boolean"},{"status","bytes"},{"priority","bytes"}},
    {"priority","contactId",{name="inbox",fields={"contactId","unread"},compact=layout=="binary" or nil}})
local welcome=create("welcome",4,{{"contactId","integer"},{"body","bytes"}},{"contactId"})
db:transaction(function()
    for id=42,46 do contacts:insert{id=id,city=id==44 and "Edmonton" or "Calgary"} end
    accounts:insert{id=1,enabled=true}
    accounts:insert{id=2,enabled=false}
    for i,id in ipairs{42,43,42,44,99,42,45,42} do
        messages:insert{id=100+i,contactId=id,accountId=i==6 and 2 or 1,
            priority="normal",status=i==6 and "archived" or "active",unread=i~=3 and i~=6 and i~=7}
    end
end)

local calgary=contacts:where("city","Calgary")
local enabled=accounts:where("enabled",true)
local eligible=messages:where("unread",true):where("contactId",calgary):where("accountId",enabled)
if provider=="memory" then
    -- Exercise admission with an instrumented provider and an owner policy.
    local function restricted()
        local called=false
        local function visit() called=true end
        fails("PERSIST.DENIED",function() messages:updateMany(eligible,visit) end)
        fails("PERSIST.DENIED",function() messages:updateMany({priority="denied"}) end)
        fails("PERSIST.DENIED",function() messages:deleteMany(eligible) end)
        fails("PERSIST.DENIED",function() welcome:insertMany(calgary,visit) end)
        assert(not called and not db.writer)
    end
    db.policy={}
    restricted()
    db.policy=nil
    local checks=0
    db.env.checkKey=function() checks=checks+1 end
    restricted()
    assert(checks==0)
    assert(messages:updateMany(messages,function() end)==0)
    assert(checks>0)
    db.env.checkKey=nil
    assert(messages:get(101).priority=="normal" and not welcome:get(42))
end
local order={}
assert(messages:updateMany(eligible,function(row)
    order[#order+1]=row.id
    row.id,row.unread=0,false
    return {priority="high"}
end)==3)
assert(table.concat(order,",")=="101,102,108")
assert(messages:get(101).unread and messages:where("priority","high"):count()==3)
local revision=db.revision
assert(messages:updateMany(eligible,{priority="high"})==0 and db.revision==revision)
local update=messages:updateMany({priority="urgent"}):where("unread",true):where("contactId",calgary)
assert(update:where("accountId",accounts:where("enabled",false)):execute()==0)
assert(update:where("accountId",enabled):execute()==3)
assert(messages:where("priority","high"):count()==0)
assert(messages:updateMany(function(row)
    if row.id==105 then return {priority="orphan"} end
end):whereNot("contactId",calgary):whereNot("status","archived"):execute()==1)
assert(messages:get(105).priority=="orphan" and messages:get(104).priority=="normal")

-- Existing changes in the writer are visible to both forward ID probes
-- and reverse compound index probes. Ordinary staged reads still reject.
db:transaction(function()
    contacts:update(44,{city="Calgary"})
    assert(messages:updateMany(eligible,{priority="latest"})==4)
    messages:update(104,{unread=false})
    assert(contacts:updateMany({label="read"}):where("id",messages,"contactId")
        :whereNot("id",messages:where("unread",true),"contactId"):execute()==2)
    contacts:update(44,{city="Edmonton"})
end)
fails("PERSIST.PLAN",function() db:transaction(function() eligible:toTable() end) end)
assert(contacts:get(44).label=="read" and contacts:get(45).label=="read" and not contacts:get(46).label)

-- An error after staging the first row aborts every change in that batch.
local function map(c)
    local id=c.id
    c.city="changed only in the mapper"
    return {id=id,contactId=id,body="Welcome "..id}
end
fails("PERSIST.DUPLICATE",function()
    welcome:insertMany(calgary,function(c)
        local r=map(c)
        r.id=1
        return r
    end)
end)
assert(not welcome:get(1))
assert(welcome:insertMany(map):from(calgary):execute()==4)
assert(contacts:get(42).city=="Calgary" and welcome:get(43).body=="Welcome 43")
fails("PERSIST.DUPLICATE",function() welcome:insertMany(calgary,map) end)
assert(welcome:deleteMany(welcome:where("contactId",contacts))==4)
assert(welcome:insertMany(calgary:whereNot("id",messages,"contactId"),map)==1)
assert(welcome:get(46) and not welcome:get(42))
fails("PERSIST.FILL",function() welcome:insertMany(contacts,function() end) end)
fails("PERSIST.BUDGET",function() messages:deleteMany():requireBounded(1):execute() end)
assert(messages:get(101))
fails("PERSIST.ABORTED",function()
    db:transaction(function()
        fails("boom",function()
            messages:updateMany(eligible,function(r)
                if r.id==102 then error("boom") end
                return {priority="discard"}
            end)
        end)
    end)
end)
assert(messages:get(101).priority=="latest")
fails("PERSIST.READ_ONLY",function()
    messages:deleteMany():where(function() contacts:delete(42) end):execute()
end)
assert(contacts:get(42))
fails("PERSIST.NO_INDEX",function()
    contacts:deleteMany():where("id",messages:where("status","archived"),"contactId"):execute()
end)
for _,bad in ipairs{
    function() welcome:insertMany(map):execute() end,
    function() contacts:insertMany(calgary,map) end,
    function() welcome:insertMany(contacts:whereNot("id",welcome),map) end,
    function() messages:deleteMany(contacts) end,
    function() messages:deleteMany(eligible:take(1)) end,
    function() messages:updateMany(eligible:select("id"),{}) end,
    function() messages:updateMany(eligible,{},{job=true}) end,
    function() welcome:insertMany(calgary,map,{job=true}) end,
    function() messages:deleteMany(eligible,{job=true}) end,
} do fails("PERSIST.PLAN",bad) end

assert(messages:deleteMany():where("status","archived"):where("contactId",calgary)
    :where("accountId",accounts:where("enabled",false)):execute()==1)
assert(messages:deleteMany(messages:whereNot("contactId",contacts))==1)
assert(messages:deleteMany():whereNot(function(r) return r.unread end)
    :between("id",101,103):execute()==1)
assert(contacts:updateMany({label="west"}):startsWith("city","Ed"):execute()==1)
local function verify()
    assert(not messages:get(103) and not messages:get(105) and not messages:get(106))
    assert(messages:where("priority","latest"):count()==4)
    assert(messages:where("contactId",42):count()==2)
    assert(welcome:where("contactId",46):count()==1)
end
verify()
db:close()
if provider~="memory" then
    db=persist.open(path,opts)
    messages,welcome=db:collection("messages"),db:collection("welcome")
    verify()
    db:close()
end
print("PQuery writes",provider,layout,"ok")
