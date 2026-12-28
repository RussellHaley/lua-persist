-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local mode,path,key=arg[1],arg[2],arg[3]
local root=mode=="baseline" and "build/lookup/base/" or "./"
package.path=root.."?.lua;"..root.."?/init.lua"
package.cpath=root.."?.so;./build/study/?.so"
local p=require("persist")
local opts={provider="tree",compression="lz4",layout="binary",encryption=key and {keyFile=key}}
local cfg={slot=1,indexes={"phone"},fields={{"phone","integer"},{"name","bytes"},{"blocked","boolean"},{"notes","bytes"}}}
if mode=="partial" then cfg.cover={phone={"name"}}
elseif mode=="full" then cfg.cover={phone={"name","blocked","notes"}} end
local db,c
local function open()
    db=p.open(path,opts)
    c=declare(db,"contacts",cfg)
end
local function phone(i) return 1000000+(i*5237)%4000 end
local function name(i) return "Person "..i end
local function timed(op,n,f)
    for i=1,n do
        local t=clock_ns()
        f(i)
        record_time(i,clock_ns()-t)
    end
    finish_time(op,n)
end
open()
timed("insert25",160,function(b)
    db:transaction(function()
        for i=b*25-24,b*25 do
            c:insert({id=i,phone=phone(i),name=name(i),blocked=i%7==0,notes=("Desk "..i.." — follow up. "):rep(4)})
        end
    end)
end)
local seed=db.env:metrics().bytes
db:close()
open()
local function read(modeName,projection,hot)
    local start=db.env:metrics().reads
    timed(modeName,1000,function(i)
        local id=hot and 511 or 1+(i*7919)%4000
        local q=c:where("phone",phone(id)):requireIndex()
        if projection then q=q:select("name") end
        local r=q:first()
        if projection then assert(r==name(id))
        else assert(r.id==id and r.phone==phone(id) and r.name==name(id) and r.blocked==(id%7==0)) end
    end)
    if start then print("READS",modeName,db.env:metrics().reads-start) end
end
read("row",false,false)
read("name",true,false)
read("hotrow",false,true)
read("hotname",true,true)
timed("miss",500,function(i) assert(c:where("phone",phone(i)+10000):requireIndex():first()==nil) end)
local function edit(field,fn)
    local start=db.env:metrics().bytes
    timed("update_"..field,100,function(i) c:update(i*37,{[field]=fn(i)}) end)
    print("WRITE","update_"..field,db.env:metrics().bytes-start)
end
edit("notes",function(i) return "revised "..i end)
edit("name",function(i) return "renamed "..i end)
edit("phone",function(i) return 2000000+i end)
print("WRITE","insert25",seed)
local m=db.env:metrics()
usage(0,m.peakPages)
db:close()
open()
assert(c:count()==4000)
for i=1,4000 do
    local j=i%37==0 and i//37 or 0
    local changed=j>0 and j<=100
    local number=changed and 2000000+j or phone(i)
    local row=c:where("phone",number):first()
    assert(row.id==i and row.name==(changed and "renamed "..j or name(i)))
    assert(c:where("phone",number):select("name"):first()==row.name)
    if changed then assert(not c:where("phone",phone(i)):first() and row.notes=="revised "..j) end
end
db:close()
print("PASS")
