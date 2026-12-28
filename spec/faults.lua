-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local p=require("persist")
local memory=require("persist.providers.memory")
local function fails(err,fn)
    local ok,msg=pcall(fn)
    assert(not ok and tostring(msg):find(err,1,true),tostring(msg))
end

fails("VOLATILE_PROVIDER",function() p.open(nil,{journal=true}) end)

-- Inject failures through exactly the same interface as a platform port.
local fail
local provider={open=function()
    local env=memory.open()
    local begin=env.begin
    function env:begin(write)
        local t=begin(self,write)
        local put,commit=t.put,t.commit
        function t:put(k,v)
            if fail=="index" and k:sub(1,1)=="x" then error("index full") end
            put(self,k,v)
        end
        function t:commit()
            if fail=="commit" then error("commit failed") end
            commit(self)
        end
        return t
    end
    return env
end}
local db=p.open(nil,{provider=provider})
local c=declare(db,"contacts",{indexes={"name"}})
local seen=0
c:subscribe(function() seen=seen+1 end)
c:insert({id=1,name="old"})
db:dispatch()
local draft=c:edit(1)
draft.name="new"
fail="commit"
fails("commit failed",function() p.save(draft) end)
assert(p.isDirty(draft) and db.revision==1 and db:dispatch()==0)
fail="index"
fails("ABORTED",function()
    db:transaction(function()
        assert(not pcall(c.update,c,1,{name="new"}))
    end)
end)
assert(c:where("name","old"):count()==1 and not c:where("name","new"):any())
assert(db.revision==1 and db:dispatch()==0)
fail=nil
p.save(draft)
db:dispatch()
assert(seen==2 and not p.isDirty(draft))
local expired
db:transaction(function(t) expired=t end)
fails("EXPIRED",function() return expired.contacts end)
local cycle={}
cycle.loop=cycle
fails("TREE",function() c:insert({id=3,name="x",ref=cycle}) end)
fails("YIELD",function() c:each(function() coroutine.yield() end) end)
fails("BUSY",function() c:each(function() db:transaction(function() end) end) end)
assert(c:count()==1)
local s=c:stream(function(receive) receive() coroutine.yield("bad") end)
c:update(1,{name="again"})
db:dispatch()
assert(s.closed and db.errors[1].code=="PERSIST.STREAM_YIELD")
db:close()

-- Coalescing, fairness and sibling fan-out, with no unsafe implicit retries.
local d=p.open(nil,{notifications={maxJobs=2,maxWindow=2}})
local a,b,e=declare(d,"a"),declare(d,"b"),declare(d,"e")
local function derive(name,watch,target)
    d:reaction(name,{watch=watch,writes={target.name},run=function(evt)
        target:insert({id=evt.items[1].id})
    end})
end
derive("ab",a,b)
derive("ae",a,e)
derive("be",b,e)
local hit={}
for i=1,3 do
    a:subscribe(function() hit[i]=true end,{mode="invalidate"})
end
a:insert({id=1})
for i=1,5 do assert(d:dispatch(1)==1) end
assert(hit[1] and hit[2] and hit[3])
assert(d.errors[1].code=="PERSIST.JOB_LIMIT" and b:count()==0 and e:count()==1)
assert(d:dispatch()==0)
d:close()

local kv=p.open_or_new()
local items=kv:open_or_new_db("names")
local created=kv.revision
assert(kv:collection("names"):count()==0)
items:add_items({a=false,b={name="B"}})
local tr=items:as_tracker(items:get_all())
tr.a=true
tr.a=false
tr.b.name="B2"
tr.c=1
tr.c=nil
tr:commit()
assert(items:get_value("b").name=="B2" and items:get_value("a")==false)
assert(items:count()==2 and kv.revision==created+2)
tr:commit()
assert(kv.revision==created+2)
local names,n=kv:list_dbs()
assert(n==1 and names[1]=="names")
kv:close()

local path=assert(arg[1])
local function overwrite(slot)
    local f=assert(io.open(path..slot,"wb"))
    assert(f:write("truncated"))
    assert(f:close())
end
local file=p.open(path)
local r=declare(file,"r")
r:insert({id=1})
r:insert({id=2})
file:close()
overwrite(".0")
file=p.open(path)
assert(file.revision==1 and declare(file,"r"):count()==1)
file:close()
overwrite(".1")
fails("CORRUPT",function() p.open(path) end)
print("PASS faults, coalescing, fairness, compatibility and torn snapshots")
