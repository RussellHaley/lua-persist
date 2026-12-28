-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua"
collectgarbage("generational")
local path,pattern,fixture,engine,codec,mode,policy,key=table.unpack(arg,1,8)
local raw=engine=="lua"
local tree=engine=="tree" or engine=="mapped"
local opts={provider=engine,layout=codec=="classic" and "classic" or "binary"}
if tree then
    opts.mergeLeaves=policy=="both" or policy=="merge"
    opts.trimBytes=1
    if mode~="plain" and mode~="aes" then opts.compression=mode:match("^[^+]+") end
    if mode:find("aes") then opts.encryption={keyFile=key} end
end
local schema={indexes={"stamp"}}
if codec~="classic" then
    schema.slot,schema.fields,schema.codec=1,{{"body","bytes"},{"stamp","integer"}},codec
end
local f=assert(io.open(fixture,"rb"))
local bodies={}
for i=1,32 do bodies[i]=assert(f:read(624)) end
f:close()
local function body(i) return bodies[i%32+1] end
local function keep(i)
    if pattern=="scattered" then return i%2==0 end
    return i>120 and i<=240
end
local d,c
local function open(file)
    if raw then sql(5,file) else
        d=require("persist").open(file,opts)
        c=declare(d,"msgs",schema)
    end
end
local function close()
    if raw then sql(6) else d:close() end
end
local function length(file)
    local h=assert(io.open(file,"rb"))
    local n=assert(h:seek("end"))
    h:close()
    return n
end
if policy=="vacuum" then sql(7,path) end
open(path)
for k=0,1199,20 do
    if raw then
        sql(0)
        for i=k+1,k+20 do sql(2,i,body(i)) end
        sql(1)
    else
        c:insertMany(20,function(i,r) i=i+k r.id,r.stamp,r.body=i,i,body(i) end)
    end
end
local initial=length(path)
local output=policy=="copy" and path..".compact" or path
local function sample(name,fn)
    local written,syncs=sql(9)
    if tree then local m=d.env:metrics() written,syncs=m.bytes,m.syncs end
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
    local _,peak=tree_sample()
    local w,s,h=sql(9)
    if tree then local m=d.env:metrics() w,s=m.bytes,m.syncs end
    print("PHASE",name,initial,length(name=="idle" and output or path),w-written,s-syncs,h,peak)
end
sample("delete",function(n)
    local k=n*20
    if raw then
        sql(0)
        for i=k+1,k+20 do if not keep(i) then sql(3,i) end end
        sql(1)
    else
        d:transaction(function()
            for i=k+1,k+20 do if not keep(i) then c:delete(i) end end
        end)
    end
    return n==59
end)
local rev=d and d.revision
if tree and (policy=="idle" or policy=="both") then
    sample("idle",function() return d:compactStep(4) end)
    assert(d:space().trimErrors==0)
end
if tree then usage() end
close()
if policy=="vacuum" then sample("idle",function() sql(8,path) return true end)
elseif policy=="copy" then sample("idle",function() sql(10,path,output) return true end) end
if not tree then usage() end
assert(tree_sample()==0)
open(output)
local n=0
for i=1,1200 do
    if raw then sql(4,i,keep(i) and body(i) or nil)
    else
        local r=c:get(i)
        if keep(i) then
            assert(r and r.body==body(i) and c:where("stamp",i):first().id==i)
            n=n+1
        else assert(not r) end
    end
end
if d then assert(d.revision==rev and c:count()==n and c:orderBy("stamp"):count()==n) end
close()
assert(tree_sample()==0)
print("PASS")
