-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root,mode,path,source,key=table.unpack(arg,1,5)
package.path=root.."/?.lua;"..root.."/?/init.lua"
collectgarbage("generational")
local p=require("persist")
local opts={provider=mode=="sqlite" and "sqlite" or mode=="lmdb" and "lmdb" or "tree",layout="binary"}
if mode=="lz4" or mode=="aes" then opts.compression="lz4" end
if mode=="aes" then opts.encryption={keyFile=key} end
local bodies={}
local f=assert(io.open(source,"rb"))
for i=0,63 do bodies[i]=assert(f:read(96)) end
f:close()
local d,c,m
local function open()
    d=p.open(path,opts)
    c=declare(d,"contacts",{slot=1,indexes={"phone"},fields={{"phone","integer"},{"name","bytes"}}})
    m=declare(d,"messages",{slot=2,indexes={"stamp"},fields={{"stamp","integer"},{"peer","integer"},{"read","boolean"},{"body","bytes"}}})
end
open()
for k=0,999,25 do
    c:insertMany(25,function(i,r) i=i+k r.id=i r.phone=i+1000000 r.name="Person "..i end)
end
for k=0,9999,25 do
    m:insertMany(25,function(i,r) i=i+k r.id=i r.stamp=i r.peer=i%1000 r.read=false r.body=bodies[i%64] end)
end
d:close()
open()
local function check(r,i)
    assert(r.id==i and r.stamp==i and r.peer==i%1000 and r.read==false and r.body==bodies[i%64])
end
local function measure(name,n,reps,fn)
    local label=name..n
    collectgarbage("collect")
    begin_sample()
    for i=1,reps do
        local start=clock_ns()
        fn(i)
        record_time(i,clock_ns()-start)
    end
    finish_time(label,reps)
end
measure("get",1,500,function(i) local id=1+i*7919%10000 check(m:get(id),id) end)
measure("phone",1,300,function(i)
    local id=1+i*89%1000
    local r=c:where("phone",id+1000000):requireIndex():first()
    assert(r.id==id and r.name=="Person "..id and r.phone==id+1000000)
end)
local q=m:orderByDescending("stamp")
for _,n in ipairs({20,100,128,129,500,1000,5000,10000}) do
    local reps=math.max(2,math.min(25,2000//n))
    local a=q:take(n)
    local b=a:select("peer")
    measure("gets",n,reps,function()
        local rows={}
        for i=1,n do rows[i]=m:get(10001-i) end
        for i=1,n do check(rows[i],10001-i) end
    end)
    measure("rows",n,reps,function()
        local rows=a:toTable()
        assert(#rows==n)
        for i=1,n do check(rows[i],10001-i) end
    end)
    measure("peers",n,reps,function()
        local ids=b:toTable()
        assert(#ids==n)
        for i=1,n do assert(ids[i]==(10001-i)%1000) end
    end)
    measure("each",n,reps,function()
        local j=0
        assert(a:each(function(r) j=j+1 check(r,10001-j) end)==n)
    end)
end
usage()
d:close()
print("PASS")
