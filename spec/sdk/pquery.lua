package.cpath="./build/?.so;"..package.cpath
local persist=require("persist")
local provider,path,layout=table.unpack(arg)
local binary=layout=="binary"
local opts={provider=provider,layout=layout}
if arg[4] then opts.encryption={keyFile=arg[4]} opts.compression="lz4" end
local function fails(code,fn)
    local ok,err=pcall(fn)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
local db=persist.open(path,opts)
local function create(name,slot,fields,indexes)
    local schema={indexes=indexes}
    if binary then schema.slot,schema.fields=slot,fields end
    return db:create(name,schema)
end
local contacts=create("contacts",1,{{"city","bytes"}},{"city"})
local accounts=create("accounts",2,{{"enabled","boolean"}})
local messages=create("messages",3,{{"contactId","integer"},{"accountId","integer"},
    {"timestamp","integer"},{"unread","boolean"}},{"timestamp","contactId",
    {name="inbox",fields={"contactId","unread"},compact=binary or nil},
    {name="byAccount",fields={"unread","accountId"}}})
db:transaction(function()
    for i=42,46 do contacts:insert{id=i,city=i==44 and "Edmonton" or "Calgary"} end
    accounts:insert{id=1,enabled=true}
    accounts:insert{id=2,enabled=false}
    for i,id in ipairs{42,43,42,44,99,42,45,42} do
        messages:insert{id=100+i,contactId=id,accountId=i==6 and 2 or 1,
            timestamp=math.min(100,120-10*i),unread=i~=3 and i~=6 and i~=7}
    end
end)
local calgary=contacts:where("city","Calgary")
local unread=messages:where("unread",true)
local q=unread:where("contactId",calgary):where("accountId",accounts:where("enabled",true))
local ordered=q:orderByDescending("timestamp"):thenByDescending("id"):select("id"):withStats()
local rows,stats=ordered:toTable()
assert(table.concat(rows,",")=="102,101,108")
assert(stats.relatedProbes==5 and stats.relatedCacheHits==3 and stats.visited==8)
assert(table.concat(ordered:toArray(),",")=="102,101,108")
assert(ordered:first()==102 and ordered:take(2):count()==2 and q:any())
assert(q:where("id",104):first()==nil and q:where("id",108):first().id==108)
assert(q:each(function() return false end)==1 and q:count()==3)
local plan=ordered:explain()
assert(plan.index=="timestamp" and #plan.related==2 and plan.related[1].strategy=="get")
local caught=contacts:where("id",messages,"contactId"):whereNot("id",unread,"contactId")
assert(caught:count()==1 and caught:first().id==45)
assert(caught:explain().related[2].index=="inbox")
assert(accounts:where("id",unread,"accountId"):count()==1)
assert(messages:whereNot("contactId",contacts):first().id==105)
assert(messages:whereNot("unread",true):count()==3)
assert(messages:whereNot(function(r) return r.unread end):count()==3)
assert(messages:whereNot("absent",true):count()==8)
assert(messages:whereNot("absent",contacts):count()==8)
assert(messages:where("absent",contacts):count()==0)
assert(messages:where("contactId",contacts):where("accountId",accounts:where("enabled",false)):count()==1)
local one={maxCandidates=1}
local token,ids,steps=nil,{},0
repeat
    local page=(token and ordered:after(token) or ordered):page(2,one)
    steps=steps+1
    assert(steps<=9 and page.stats.visited<=1 and not page.previous)
    if steps==3 then assert(#page.rows==0 and page.next) end
    ids[#ids+1]=page.rows[1]
    token=page.next
until not token
assert(table.concat(ids,",")=="102,101,108")
local first=ordered:page(1,{maxCandidates=8})
assert(first.stats.visited==1 and first.rows[1]==102 and first.next)
assert(ordered:after(first.next):page(2,one).rows[1]==101)
local normal=ordered:page(2)
assert(ordered:after(normal.next):page(2).rows[1]==108)
fails("PAGE",function() ordered:page(1,{maxCandidates=0}) end)
fails("PAGE",function() ordered:before(first.next):page(1,one) end)
fails("TOKEN",function() ordered:after(first.next):page(1) end)
fails("TOKEN",function() ordered:whereNot("unread",false):after(first.next):page(1,one) end)
fails("NO_INDEX",function() contacts:where("id",messages:where("timestamp",100),"contactId"):count() end)
fails("PLAN",function() q:where("id",messages:take(1)) end)
fails("PLAN",function() q:where("id",contacts:where(function() end)) end)
fails("PLAN",function() q:subscribe(function() end) end)
fails("PLAN",function() messages:updateMany(q,function() return {} end) end)
fails("ID",function() messages:whereNot("unread",contacts):count() end)
local other=persist.open()
local foreign=other:create("contacts")
fails("PLAN",function() messages:where("contactId",foreign) end)
other:close()
-- Changing only a related condition must also invalidate the signature.
local changed=unread:where("contactId",contacts:where("city","Edmonton"))
    :where("accountId",accounts:where("enabled",true))
    :orderByDescending("timestamp"):thenByDescending("id"):select("id")
fails("TOKEN",function() changed:after(first.next):page(1,one) end)
fails("PLAN",function() messages:where("id",contacts:select("id")) end)
fails("PLAN",function() messages:where("id",contacts:orderBy("id")) end)
fails("BUDGET",function() ordered:requireBounded(1):toTable() end)
if provider=="memory" and not binary then
    -- Force a provider error during the absence check. The next request
    -- must get a fresh reader, with no partial negative decision retained.
    local begin=db.env.begin
    db.env.begin=function(env,write)
        local tx=begin(env,write)
        tx.get=function() error("PERSIST.TEST_READ") end
        return tx
    end
    fails("TEST_READ",function() messages:whereNot("contactId",contacts):count() end)
    db.env.begin=begin
    assert(messages:whereNot("contactId",contacts):count()==1)
    local refs=db:create("refs")
    refs:insert{id=1,ref=42}
    refs:insert{id=2,ref="42"}
    refs:insert{id=3,ref="42"}
    local misses,s=refs:whereNot("ref",contacts):withStats():toTable()
    assert(#misses==2 and misses[1].id==2 and s.relatedProbes==2 and s.relatedCacheHits==1)
    local many=db:create("many")
    many:insertMany(132,function(i,r) r.id=i r.ref=(i-1)%66 end)
    local _,counts=many:where("ref",contacts):withStats():toTable()
    assert(counts.relatedCacheHits==64 and counts.relatedProbes==68)
    local long=db:create("long")
    long:insertMany(32,function(i,r) r.id=i r.ref=string.rep("x",90)..(i%16) end)
    local _,bytes=long:whereNot("ref",contacts):withStats():toTable()
    assert(bytes.relatedCacheHits==11 and bytes.relatedProbes==21)
end
contacts:insert{id=99,city="Calgary"}
fails("STALE",function() ordered:after(first.next):page(1,one) end)
assert(q:count()==4)
db:close()
if provider~="memory" then
    db=persist.open(path,opts)
    assert(db:collection("messages"):whereNot("contactId",db:collection("contacts")):count()==0)
    db:close()
end
print("PQuery",provider,layout,"ok")
