-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root,mode,path,n=arg[1],arg[2],arg[3],tonumber(arg[4])
package.path=root.."/?.lua;"..root.."/?/init.lua"
package.cpath="./build/five/?.so;./build/?.so"
local persist=require("persist")
local new=root=="."
local opts={provider=mode,layout="binary"}
local schema={slot=1,indexes={"peer"},
    fields={{"peer","integer"},{"account","integer"},{"archived","boolean"},{"activity","integer"},{"unread","boolean"}}}
if new then schema.indexes[2]={name="inbox",fields={"account","archived","activity"}} end
local function open()
    local d=persist.open(path,opts)
    return d,declare(d,"threads",schema)
end
local d,c=open()
local function metrics() return d.env.metrics and d.env:metrics() or {} end
local start=clock_ns()
for k=0,n-1,40 do
    c:insertMany(40,function(j,r)
        local i=k+j
        r.id=i r.peer=i*2 r.account=i%5==0 and 1 or (i%7==0 and 2 or 3)
        r.archived=i%13==0 r.activity=(i*73%10007)//9 r.unread=i%4==0
    end)
end
local load=clock_ns()-start
local writes=metrics().bytes or -1
d:close()
collectgarbage()
start=clock_ns()
d,c=open()
local reopen=clock_ns()-start
local q=c:where("account",1):where("archived",false)
local function selectRow(r) return {id=r.id,peer=r.peer,activity=r.activity,unread=r.unread} end
local function sort(a,b)
    if a.activity==b.activity then return a.id>b.id end
    return a.activity>b.activity
end
local function scan()
    local rows=q:select(selectRow):toTable()
    table.sort(rows,sort)
    return {table.unpack(rows,1,12)}
end
local read=scan
if new then
    q=q:orderByDescending("activity"):select({"id","peer","activity","unread"}):requireIndex():requireBounded(64)
    read=function() return q:page(12).rows end
end
local prior=metrics().reads
start=clock_ns()
local first=read()
local cold=clock_ns()-start
local pages=prior and metrics().reads-prior or -1
local function measure(name,times,fn)
    for i=1,times do
        local t=clock_ns()
        local r=fn(i)
        record_time(i,clock_ns()-t)
        if name=="read" then
            for j,v in ipairs(first) do assert(r[j].id==v.id) end
        end
    end
    finish_time(name,times)
end
measure("read",n==1000 and 100 or 21,read)
usage(metrics().sqliteHeap or 0,0)
local ids={}
for i,r in ipairs(first) do ids[i]=r.id end
print(table.concat({"INFO",load,reopen,writes,cold,pages,table.concat(ids,"-")},","))
for _,size in ipairs({12,64,256}) do
    local keys={}
    for i=1,size do keys[i]=(i*73)%n+1 end
    measure("single"..size,50,function()
        local a={}
        for i,id in ipairs(keys) do
            local r=c:get(id)
            a[i]={id=id,found=r~=nil,value=r}
        end
        return a
    end)
    if new then measure("batch"..size,50,function() return c:getMany(keys) end) end
end
if new then
    local events=0
    q:take(12):subscribe(function() events=events+1 end)
    local times={}
    measure("dispatch",1,function() return d:dispatch() end)
    for i=1,100 do
        start=clock_ns()
        c:update(first[1].id,{activity=2000+i})
        record_time(i,clock_ns()-start)
        start=clock_ns()
        d:dispatch()
        times[i]=clock_ns()-start
    end
    assert(events==100 and #d.errors==0)
    finish_time("write",100)
    for i,t in ipairs(times) do record_time(i,t) end
    finish_time("window",100)
    local badge=c:where("unread",true)
    measure("badge",10,function() assert(badge:count()==n//4) end)
end
d:close()
