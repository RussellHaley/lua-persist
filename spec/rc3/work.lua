-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
dofile("spec/rc3/setup.lua")
local p=require("persist")
local raw=require("persist.providers.lmdb")
local path,n,cover=arg[1],tonumber(arg[2]),arg[3]=="cover"
local people,jobs=n//10,n==10000 and 1000 or 100000
-- Test-only policy for synthetic numeric sequences. No private search keys.
local provider={}
function provider.open(file,opts)
    local env,h={},raw.open(file,opts)
    function env:authority() return "synthetic" end
    function env:authorize(r)
        return (r.index=="id" or (r.index=="activity" and r.collection=="threads"))
            and (r.operation~="iterate" or (r.budget and r.budget<=64))
    end
    function env:begin(write)
        local t=h:begin(write)
        return {get=function(_,k) local v=t:get(k) if v then return records.open(k,v) end end,
            put=function(_,k,v) t:put(k,records.seal(k,v)) end,
            seek=function(_,...) local k,v=t:seek(...) if k then return k,records.open(k,v) end end,
            cursor=function(_,...) local it=t:cursor(...) return function()
                local k,v=it() if k then return k,records.open(k,v) end end end,
            del=function(_,k) t:del(k) end,abort=function() t:abort() end,commit=function() t:commit() end}
    end
    function env:close() h:close() end
    return env
end
local manifest={
    {"contacts",people,{{"label","bytes"}}},
    {"threads",people,{{"activity","integer"},{"unread","integer"},{"blocked","boolean"},{"detail","bytes"}}},
    {"messages",n,{{"thread","integer"},{"body","bytes"}}},
    {"receipts",n,{{"message","integer"}}},
    {"flow",n,{{"message","integer"}}},
    {"jobs",jobs,{{"status","integer"}}},
    {"badge",1,{{"total","integer"}}}}
local function open(file)
    local d=p.open(file,{provider=provider,layout="binary",mapBytes=268435456})
    for i,m in ipairs(manifest) do
        local schema={slot=i,fields=m[3]}
        if i==2 then
            schema.indexes={"activity"}
            if cover then schema.cover={activity={"unread","blocked"}} end
        end
        declare(d,m[1],schema)
    end
    return d,d.collections
end
local d,c=open(path)
local function fill(col,num,fn)
    for k=0,num-1,40 do
        col:insertMany(math.min(40,num-k),function(i,r) r.id=k+i fn(r,r.id) end)
    end
end
fill(c.contacts,people,function(r,i) r.label="Test "..i end)
fill(c.threads,people,function(r,i)
    r.activity=i r.unread=0 r.blocked=i%17==0 r.detail=("metadata"):rep(10)
end)
fill(c.jobs,jobs,function(r,i) r.status=i%3 end)
c.badge:insert({id=1,total=0})
local function inbound(i)
    local id=(i-1)%people+1
    c.receipts:insert({id=i,message=i})
    c.messages:insert({id=i,thread=id,body="Sample synthetic inbound"})
    c.threads:update(id,{unread=c.threads:get(id).unread+1,activity=people+i})
    c.badge:update(1,{total=i})
    c.flow:insert({id=i,message=i})
end
for k=1,n-100,20 do
    d:transaction(function() for i=k,k+19 do inbound(i) end end)
end
local function inbox()
    return c.threads:orderByDescending("activity"):select({"id","activity","unread","blocked"})
        :requireIndex():requireBounded(64):withStats()
end
local q=inbox()
local a,queue,notify,stamp={}, {},{},nil
local sub=q:take(12):subscribe(function() queue[#queue+1]=clock_ns()-stamp end)
local startFile=storage_stats(path)
local start=meter()
phase()
for i=n-99,n do
    local t=clock_ns()
    d:transaction(function() inbound(i) end)
    stamp=clock_ns()
    a[#a+1]=stamp-t
    d:dispatch()
    notify[#notify+1]=clock_ns()-stamp
end
local heap=phase()
local bytes,live,peak=meter()
assert(#queue==100 and c.badge:get(1).total==n)
local function report(op,times)
    for i,v in ipairs(times) do record_time(i,v) end
    finish_time(op,#times)
end
report("write",a) report("queue_to_callback",queue) report("dispatch",notify)
print("WRITE",bytes-start,storage_stats(path)-startFile,heap,peak-live,peak)
sub:close()
local function check(page,id,redact)
    assert(#page.rows==math.min(12,id))
    for i,r in ipairs(page.rows) do
        local expected=id+1-i
        assert(r.id==expected and r.activity==n+expected and r.detail==nil)
        assert((redact and r.unread==nil) or (not redact and r.unread==10))
    end
    assert(page.stats.primaryFetches==(cover and 0 or page.stats.visited))
end
local function bench(label,fn)
    phase() meter()
    for i=1,100 do local t=clock_ns() fn() record_time(i,clock_ns()-t) end
    local lua=phase()
    local _,base,high=meter()
    finish_time(label,100)
    print("PEAK",label,lua,high-base)
end
for _,id in ipairs({people,people//2,12}) do
    local bounded=q:between("activity",n+1,n+id)
    bench(id==people and "first" or id==12 and "last" or "middle",function() check(bounded:page(12),id,false) end)
end
bench("empty",function() assert(#q:between("activity",0,1):page(12).rows==0) end)
bench("sparse",function()
    local ok,e=d:attempt(function() return q:where("unread",0):page(12) end)
    assert(not ok and e.category=="budget" and e.stats.visited==64)
end)
bench("blocked",function()
    local id=people
    local page=q:where("blocked",false):page(12)
    assert(#page.rows==12)
    for _,r in ipairs(page.rows) do
        if id%17==0 then id=id-1 end
        assert(r.id==id and not r.blocked) id=id-1
    end
end)
bench("redacted",function() check(q:select({"id","activity"}):page(12),people,true) end)
assert(q:select({"id","detail"}):page(1).stats.primaryFetches==2)
local baseFile=storage_stats(path)
local begin=clock_ns()
local b,dest=open(path..".staged")
for _,m in ipairs(manifest) do
    local name,num=m[1],m[2]
    for k=0,num-1,40 do
        local ids={}
        for i=k+1,math.min(num,k+40) do ids[#ids+1]=i end
        local rows=c[name]:getMany(ids)
        b:transaction(function()
            for _,r in ipairs(rows) do dest[name]:insert(assert(r.value)) end
        end)
    end
end
local elapsed=clock_ns()-begin
local staged=storage_stats(path..".staged")
b:close() d:close()
d,c=open(path..".staged")
check(inbox():page(12),people,false)
assert(c.messages:get(n).thread==people and c.flow:get(n).message==n and c.badge:get(1).total==n)
d:close()
local _,left,high=meter()
assert(left==0,left)
usage(0,0)
print("PASS",elapsed,baseFile,staged,high)
