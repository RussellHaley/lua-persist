-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua"
collectgarbage("generational")
local p=require("persist")
local path,mode,policy,pattern=arg[1],arg[2],arg[3],arg[4]
local opts={provider="tree",trimBytes=1,layout="binary",
    mergeLeaves=policy=="merge" or policy=="both"}
if mode=="lz4" then opts.compression="lz4" end
local schema={slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}}
local d=p.open(path,opts)
local c=declare(d,"msgs",schema)
local count=1200
local bodies={}
math.randomseed(17)
for i=1,32 do
    local b={}
    for j=1,384 do b[j]=string.char(math.random(0,255)) end
    bodies[i]=table.concat(b)..string.rep("xyz",80)
end
local function keep(i)
    if pattern=="scattered" then return i%2==0 end
    return i>count*0.1 and i<=count*0.2
end
local function body(i) return bodies[i%32+1] end
for k=0,count-1,20 do
    c:insertMany(20,function(i,r) i=i+k r.id,r.stamp,r.body=i,i,body(i) end)
end
local initial=d:space()
local function sample(name,fn)
    local m=d.env:metrics()
    tree_sample()
    begin_sample()
    local n=0
    repeat
        local start=clock_ns()
        local done=fn(n)
        local elapsed=clock_ns()-start
        n=n+1
        record_time(n,elapsed)
        assert(n<2000)
    until done
    finish_time(name,n)
    local live,peak,growth=tree_sample()
    local x,s=d.env:metrics(),d:space()
    print("PHASE",name,initial.fileBytes,s.fileBytes,s.liveBytes,s.previousBytes,s.reusableBytes,
          s.merges or 0,s.trims,x.bytes-m.bytes,x.syncs-m.syncs,live,peak,growth)
end
sample("delete",function(n)
    local k=n*20
    d:transaction(function()
        for i=k+1,k+20 do if not keep(i) then c:delete(i) end end
    end)
    return k+20==count
end)
local rev=d.revision
if policy=="idle" or policy=="both" then
    sample("idle",function() return d:compactStep(4) end)
end
assert(d:space().trimErrors==0)
usage()
d:close()
assert(tree_sample()==0)
d=p.open(path,opts)
c=declare(d,"msgs",schema)
assert(d.revision==rev)
local n=0
for i=1,count do
    local r=c:get(i)
    if keep(i) then
        assert(r and r.body==body(i) and c:where("stamp",i):first().id==i)
        n=n+1
    else assert(r==nil) end
end
assert(c:count()==n and c:orderBy("stamp"):count()==n)
d:close()
assert(tree_sample()==0)
print("PASS")
