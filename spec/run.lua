-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local persist=require("persist")
local backend=arg[1] or "memory"
local path=arg[2] or root.."build/spec-"..backend
local function open()
    return persist.open(path,{provider=backend})
end
local total=0
local function check(ok,why)
    assert(ok,why or ("failed check "..(total+1)))
    total=total+1
end
local function fails(code,fn)
    local ok,err=pcall(fn)
    check(not ok and tostring(err):find(code,1,true),code.." expected, got "..tostring(err))
end
local db=open()
local function messages(d)
    return declare(d,"messages",{indexes={"stamp","read"}})
end
local m=messages(db)
local summary=declare(db,"summary")
local badge=declare(db,"badge")
local function row(id)
    return {id=id,stamp=id,read=false,detail={label="msg"..id}}
end
if arg[3]=="reopen" then
    check(m:get(2).detail.label=="changed")
    check(m:orderByDescending("stamp"):first().id==4)
    check(summary:get(1).count==3)
    db:close()
    print("PASS restart "..backend)
    return
end
check(db.revision==0)
local q=m:where("read",false):orderByDescending("stamp"):take(2)
check(q:explain().index=="stamp")
local events={}
local sub=q:subscribe(function(e) events[#events+1]=e end)
local calls=0
local stream=m:stream(function(receive)
    while true do
        local change=receive()
        calls=calls+1
        check(change.new==m:count())
    end
end,{mode="count"})
db:transaction(function(tx)
    for i=1,3 do tx.messages:insert(row(i)) end
    check(tx.messages:count()==3)
end)
check(#events==0 and calls==0)
check(db:dispatch()==2 and #events==1 and calls==1)
check(events[1].added[1].id==3 and events[1].added[2].id==2)
check(m:where("read",false):requireIndex():count()==3)
check(m:where("id",2):first().stamp==2)
check(m:select("read"):first()==false)
fails("NO_INDEX",function() m:where("other",1):requireIndex():count() end)
local evaluated=0
local narrow=m:where(function(r) evaluated=evaluated+1 return r.id>1 end):take(1)
check(evaluated==0 and narrow:first().id==2 and evaluated==2)
check(narrow:first().id==2 and evaluated==4)
local original=db.revision
db:transaction(function(tx)
    tx.messages:update(2,{stamp=56})
    tx.messages:update(2,{stamp=2})
    tx.messages:insert(row(8))
    tx.messages:delete(8)
    tx.messages:delete(3)
    tx.messages:insert(row(3))
end)
check(db.revision==original and db:dispatch()==0)
fails("cancel",function()
    db:transaction(function(tx)
        tx.messages:delete(1)
        tx.messages:insert(row(9))
        error("cancel")
    end)
end)
check(m:get(1) and not m:get(9) and db:dispatch()==0)
fails("YIELD",function()
    db:transaction(function(tx) tx.messages:delete(1) coroutine.yield() end)
end)
check(m:get(1)~=nil)
local a,b=m:edit(2),m:edit(2)
a.detail.label="changed"
check(persist.isDirty(a))
persist.revert(a)
check(not persist.isDirty(a))
a.detail.label="changed"
persist.save(a)
fails("CONFLICT",function() persist.save(b) end)
db:dispatch()
check(#events==2 and events[2].updated[1].id==2)
m:insert(row(4))
db:dispatch()
check(events[3].added[1].id==4 and events[3].removed[1].id==2)
check(#events[3].moved==0 and m:get(2) and calls==2)
sub:pause()
m:update(3,{stamp=6})
db:dispatch()
check(#events==3)
sub:resume()
db:dispatch()
check(#events[4].moved==2)
m:update(3,{stamp=3})
m:update(3,{stamp=6})
db:dispatch()
check(#events==4)
m:update(3,{stamp=3})
db:dispatch()
sub:close()
stream:close()
local bad=m:subscribe(function() m:delete(1) end,{mode="invalidate"})
m:update(1,{read=true})
db:dispatch()
check(bad.closed and db.errors[1].code=="PERSIST.READ_ONLY" and m:get(1))
local function react(name,source,target,fn)
    db:reaction(name,{watch=source,writes={target.name},run=fn})
end
local chain
react("summary",m,summary,function(e,tx)
    chain=e.chain
    check(#e.items==1 and e.items[1].operation=="update")
    tx.summary:insert({id=1,count=tx.messages:where("read",false):count()})
end)
react("badge",summary,badge,function(e,tx)
    check(e.depth==2 and e.chain==chain)
    tx.badge:insert({id=1,n=tx.summary:get(1).count})
end)
fails("REACTION_CYCLE",function() react("circle",badge,m,function() end) end)
m:update(1,{detail={label="new"}})
fails("PENDING",function() db:close() end)
check(db:dispatch()==1 and summary:get(1).count==3 and not badge:get(1))
check(db:dispatch()==1 and badge:get(1).n==3)
react("illegal",badge,declare(db,"elsewhere"),function(_,tx) tx.messages:delete(2) end)
badge:update(1,{n=4})
db:dispatch()
check(db.errors[2].code=="PERSIST.WRITE_SCOPE" and m:get(2))
check(db:dispatch()==0)
db:close()
if backend~="memory" then
    local reopened=open()
    fails("SCHEMA",function() declare(reopened,"messages") end)
    check(messages(reopened):count()==4)
    reopened:close()
end

local function limited(limits)
    local d=persist.open(nil,{notifications=limits})
    local x,y,z=declare(d,"x"),declare(d,"y"),declare(d,"z")
    d:reaction("xy",{watch=x,writes={"y"},run=function(_,tx) tx.y:insert({id=1}) end})
    d:reaction("yz",{watch=y,writes={"z"},run=function(_,tx) tx.z:insert({id=1}) end})
    x:insert({id=1})
    return d,x,y,z
end
for k,code in pairs({maxDepth="DEPTH_LIMIT",maxJobs="JOB_LIMIT",maxWrites="WRITE_LIMIT"}) do
    local d,x,y,z=limited({[k]=1})
    d:dispatch()
    check(d.errors[1].code=="PERSIST."..code and x:count()==1 and not y:any() and not z:any())
    d:close()
end
local d,x=limited({maxPending=1})
fails("QUEUE_FULL",function() x:insert({id=2}) end)
check(x:count()==1)
d:dispatch()
d:dispatch()
d:close()
print("PASS LuaPersist "..backend.." "..total.." checks ".._VERSION)
