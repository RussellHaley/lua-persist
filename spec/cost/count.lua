-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath="./build/?.so;"..package.cpath
local p=require("persist")
local mode,path=arg[1],arg[2]
local opts={provider=mode,layout=arg[3] or "binary",compression=arg[4]}
local schema={counts={{unread=true},{account=1,unread=true,archived=false},{unread=false}}}
if opts.layout=="binary" then
    schema.slot=1
    schema.fields={{"unread","boolean"},{"account","integer"},{"archived","boolean"}}
end
local d=p.open(path,opts)
local c=declare(d,"inbox",schema)
local function fail(code,fn)
    local ok,msg=pcall(fn)
    assert(not ok and tostring(msg):find("PERSIST."..code,1,true),tostring(msg))
end
local function queries()
    return c:where("unread",true),c:where("archived",false):where("unread",true):where("account",1)
end
local badge,active=queries()
assert(badge:count()==0 and badge:explain().countSlot==1 and active:explain().countSlot==2)
assert(not badge:where("archived",false):explain().countSlot)
assert(not badge:where("unread",false):explain().countSlot)
assert(not badge:select("id"):explain().countSlot)
assert(not badge:take(2):explain().countSlot)
fail("COUNTS",function() declare(d,"bad",{counts={{a=true},{a=true}}}) end)
local function check()
    local a,b,n=0,0,0
    c:each(function(r)
        n=n+1
        if r.unread then
            a=a+1
            if r.account==1 and not r.archived then b=b+1 end
        end
    end)
    assert(badge:count()==a and active:count()==b and c:where("unread",false):count()==n-a)
end
c:insertMany(40,function(i,r)
    r.id=i r.unread=false r.account=i%3 r.archived=false
end)
check()
local calls,last=0,0
local sub=badge:subscribe(function(e) calls=calls+1 last=e.new end,{mode="count"})
d:transaction(function()
    c:update(1,{unread=true})
    assert(badge:count()==1 and active:count()==1)
    c:delete(1)
    assert(badge:count()==0)
    c:insert({id=1,unread=true,archived=false,account=1})
end)
assert(calls==0)
d:dispatch()
assert(calls==1 and last==1)
assert(not pcall(d.transaction,d,function()
    c:update(2,{unread=true})
    assert(badge:count()==2)
    error("rollback")
end))
assert(badge:count()==1)
d:transaction(function()
    c:update(2,{unread=true})
    c:update(2,{unread=false})
    c:update(1,{archived=true})
end)
d:dispatch()
assert(calls==1 and active:count()==0)
sub:close()
math.randomseed(71)
for _=1,35 do
    d:transaction(function()
        for _=1,4 do
            local i=math.random(40)
            local r={id=i,unread=math.random(2)==1,archived=math.random(3)==1,account=math.random(3)}
            if not c:get(i) then c:insert(r)
            elseif math.random(6)==1 then c:delete(i)
            else c:update(i,r) end
        end
    end)
    check()
end
assert(badge:take(1):count()==1)
fail("BUDGET",function() badge:requireBounded(1):count() end)
if mode~="memory" then
    d:close()
    d=p.open(path,opts)
    local defs=schema.counts
    schema.counts=nil
    fail("SCHEMA",function() declare(d,"inbox",schema) end)
    schema.counts=defs
    c=declare(d,"inbox",schema)
    badge,active=queries()
    check()
end
-- Simulate a missing vector in this disposable store. Never return a false zero.
local t=d.env:begin(true)
t:del(c.countKey)
t:commit()
fail("COUNT_STATE",function() badge:count() end)
d:close()
print("PASS counts",mode,opts.layout)
