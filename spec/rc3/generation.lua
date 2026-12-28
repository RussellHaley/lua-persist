-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
dofile("spec/rc3/setup.lua")
local copy=require("persist.generation")
local p=require("persist")
local names={"threads","messages","tombstones"}
local function open(new)
    local d=p.open(arg[1]..(new and "-new" or ""),{provider="lmdb",mapBytes=16777216,
        layout=new and "binary" or "classic"})
    for i,name in ipairs(names) do
        declare(d,name,new and {slot=i,fields={{"link","integer"},{"unread","boolean"}},
            indexes={"link",{name="mix",compact=true,fields={"unread","link"}}},
            counts={{unread=true}},cover={link={"unread"}}} or {})
    end
    return d
end
local a,b=open(false),open(true)
for _,name in ipairs(names) do
    a.collections[name]:insertMany(100,function(i,r) r.id=i r.link=i r.unread=i%3==1 end)
end
local function check(name,r,all)
    return name=="threads" or all[name=="messages" and "threads" or "messages"]:get(r.link)~=nil
end
local seen={}
local start=clock_ns()
for i=1,16 do
    local done,n,name=copy(a,b,names,"generation-4",20,check)
    assert(done==(i==16) and n==math.min(300,i*20))
    if name and not seen[name] then
        seen[name]=true
        b:close() a:close()
        a,b=open(false),open(true)
        assert(not pcall(copy,a,b,names,"generation-5",20,check))
        assert(not pcall(copy,a,b,{"messages","threads","tombstones"},"generation-4",20,check))
    end
end
local elapsed=clock_ns()-start
assert(not pcall(copy,a,b,names,"generation-4",20,function() return false end))
local tx=b.env:begin(true)
tx:del(assert(tx:cursor(b.collections.messages.indexPrefix,false)()))
tx:commit()
assert(not pcall(copy,a,b,names,"generation-4",20,check))
usage(0,0)
print("PASS",elapsed,b:capacity().highWaterBytes)
b:close() a:close()
