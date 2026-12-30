package.cpath="./build/?.so;"..package.cpath
local persist=require("persist")
local provider,path=table.unpack(arg)
local db=persist.open(path,{provider=provider,layout="binary"})

local function collection(name,slot,fields,indexes)
    return db:create(name,{slot=slot,fields=fields,indexes=indexes})
end
local contacts=collection("contacts",1,{{"city","bytes"}})
contacts:insert{id=-70,city="Calgary"}
contacts:insert{id=-7,city="Calgary"}
contacts:insert{id=5,city="Edmonton"}
contacts:insert{id=31,city="Calgary"}
contacts:insert{id=130,city="Calgary"}
local messages=collection("messages",2,{{"contactId","integer","optional"},{"unread","boolean"}},{"unread"})
for i,id in ipairs{-71,-70,-69,-7,-6,5,31,129,130,131} do
    messages:insert{id=i,contactId=id,unread=true}
end
messages:insert{id=11,unread=true}
messages:insert{id=12,contactId=31,unread=false}

local related=contacts:where("city","Calgary")
local q=messages:where("unread",true):where("contactId",related):withStats()
local function check(query,n,bitmapRows)
    local count,stats=query:count()
    local rows=query:toTable()
    assert(count==n and #rows==n)
    assert(stats.bitmapRows==bitmapRows,tostring(stats.bitmapRows))
    return stats
end
assert(check(q,4,5).relatedProbes==0)
check(messages:where("unread",true):whereNot("contactId",related):withStats(),7,5)
assert(q:take(1):count()==1 and q:any())
assert(q:where("id",4):count()==1)
-- A new count observes the related commit.
contacts:insert{id=-69,city="Calgary"}
check(q,5,6)

local sparse=collection("sparse",3,{{"city","bytes"}})
sparse:insert{id=-2147483647-1,city="Calgary"}
sparse:insert{id=2147483647,city="Calgary"}
local wide=messages:where("contactId",sparse):withStats()
assert(check(wide,0,0).relatedProbes>0)
local mixed=collection("mixed",4,{{"city","bytes"}})
mixed:insert{id=31,city="Calgary"}
mixed:insert{id="31",city="Edmonton"}
assert(check(messages:where("contactId",mixed):withStats(),2,0).relatedProbes>0)

-- Two eligible dense maps would exceed the aggregate word budget.
local denseA=collection("denseA",5,{{"city","bytes"}})
local denseB=collection("denseB",6,{{"city","bytes"}})
for _,c in ipairs{denseA,denseB} do
    c:insert{id=-12000,city="Calgary"}
    c:insert{id=31,city="Calgary"}
    c:insert{id=12000,city="Calgary"}
end
local combined=messages:where("contactId",denseA):where("contactId",denseB):withStats()
local stats=check(combined,2,3)
assert(stats.bitmapBytes<=4096 and stats.relatedProbes>0)
db:close()
print("PQuery bitmap",provider,"ok")
