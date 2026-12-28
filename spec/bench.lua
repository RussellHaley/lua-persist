-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local persist=require("persist")
local now=require("lp_native").clock
local engine,path=arg[1],arg[2]
local large=arg[3]=="large"
local nc,nm,nj=1000,10000,1000
if large then nc,nm,nj=10000,100000,100000 end
local db,c,m,j,counts
local function open()
    db=persist.open(path,{provider=engine,journal=true})
    c=declare(db,"contacts",{indexes={"phone"}})
    m=declare(db,"messages",{indexes={"stamp"}})
    j=declare(db,"jobs")
    counts=declare(db,"counts")
    db:reaction("activity",{version=1,watch=j,writes={"counts"},run=function(event,tx)
        tx.counts:insert({id=event.revision,n=#event.items})
    end})
    if db.blocked then db:resumeReactions() end
end
local function timed(name,n,fn)
    local samples={}
    local start=db.env:metrics()
    local total=0
    for i=1,n do
        local a=now()
        fn(i)
        local dt=(now()-a)%2000000000
        total=total+dt
        samples[i]=dt
    end
    local finish=db.env:metrics()
    table.sort(samples)
    print(table.concat({"DATA",name,n,total,samples[(n+1)//2],samples[(n*95+99)//100],
        samples[n],finish.bytes-start.bytes,finish.syncs-start.syncs,
        finish.peakPages or 0,finish.sqliteHeap or 0},","))
end
open()
local body=string.rep("message ",12)
local function seed(name,collection,n,make)
    timed(name,n//25,function(batch)
        db:transaction(function()
            for id=(batch-1)*25+1,batch*25 do collection:insert(make(id)) end
        end)
        if collection==j then assert(db:dispatch()==1 and not db.blocked) end
    end)
end
seed("contacts",c,nc,function(i) return {id=i,phone=1000000+i,name="Person "..i} end)
seed("messages",m,nm,function(i) return {id=i,stamp=i,peer=i%nc,body=body,read=false} end)
seed("jobs",j,nj,function(i) return {id=i,source=i,kind="refresh"} end)
db:close()
local start=now()
open()
print("OPEN,"..((now()-start)%2000000000))
assert(m:get(nm).stamp==nm and j:get(nj).id==nj and counts:count()==nj//25)
timed("get",500,function(i)
    local k=1+(i*7919)%nm
    assert(m:get(k).stamp==k)
end)
timed("phone",300,function(i)
    local k=1+(i*89)%nc
    assert(c:where("phone",1000000+k):requireIndex():first().id==k)
end)
local q=m:orderByDescending("stamp"):take(20)
timed("latest20",100,function()
    local a=q:toTable()
    assert(#a==20 and a[1].id==nm and a[20].id==nm-19)
end)
timed("update",100,function(i) m:update(1+(i*97)%nm,{read=true}) end)
timed("enqueue",50,function(i) j:insert({id=nj+i,source=i,kind="refresh"}) end)
timed("react",50,function() assert(db:dispatch(1)==1 and not db.blocked) end)
assert(#db.errors==0 and counts:count()==nj//25+50)
db:close()
open()
assert(#db.queue==0 and counts:count()==nj//25+50 and m:get(98).read)
db:close()
print("PASS benchmark "..engine)
