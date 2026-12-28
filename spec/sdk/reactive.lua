-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.cpath="./build/?.so;"..package.cpath
local p=require("persist")
local db=p.open(arg[2],{provider=arg[1]})
local c=declare(db,"events",{indexes={"unread",{name="live",fields={"account","time"}}}})
local ref={}
local function row(i,t) return {id=i,account=1,time=t,unread=t%2==0} end
db:transaction(function()
    for i=1,40 do ref[i]=row(i,i//2) c:insert(ref[i]) end
end)
local q=c:where("account",1):orderByDescending("time"):select({"id","time"}):requireBounded(12):take(12)
local events,count,changes=0,0
local sub=q:subscribe(function(e)
    events=events+1 changes=e
    assert(not db.writer and not pcall(c.delete,c,1))
end,{initial=true})
local badge=c:where("unread",true):subscribe(function(e) count=e.new end,{mode="count",initial=true})
local last,old={},{}
local function check()
    local ids,n={},0
    for i,r in pairs(ref) do
        if r.unread then n=n+1 end
        if r.account==1 then ids[#ids+1]=i end
    end
    table.sort(ids,function(a,b)
        if ref[a].time==ref[b].time then return a>b end
        return ref[a].time>ref[b].time
    end)
    local before=events
    changes=nil
    db:dispatch()
    assert(count==n and #db.errors==0)
    local actual=q:toTable()
    local now,expected={},{}
    local function need(k,id,pos) expected[k..id]=pos end
    local retained=0
    for i=1,math.min(12,#ids) do
        local id=ids[i]
        now[id]={pos=i,time=ref[id].time}
        assert(actual[i].id==id and actual[i].time==ref[id].time)
        if not old[id] then need("added",id,i)
        else
            if old[id].time~=ref[id].time then need("updated",id,i) end
            retained=retained+1
            now[id].rank=retained
        end
    end
    retained=0
    for i,r in ipairs(last) do
        if not now[r.id] then need("removed",r.id,i)
        else
            retained=retained+1
            if retained~=now[r.id].rank then need("moved",r.id,now[r.id].pos) end
        end
    end
    assert(events==before+(next(expected) and 1 or 0))
    if changes then
        for _,k in ipairs({"added","removed","updated","moved"}) do
            for _,e in ipairs(changes[k]) do
                assert(expected[k..e.id]==e.position)
                expected[k..e.id]=nil
            end
        end
    end
    assert(not next(expected))
    last,old=actual,now
end
check()
c:update(40,{note="private"})
c:update(40,{time=0}) c:update(40,{time=20})
assert(not pcall(db.transaction,db,function() c:delete(40) error("rollback") end))
check()
sub:pause()
for i=1,100 do c:update(1,{time=i}) end
ref[1].time=100
assert(sub.dirty and #db.queue==0)
sub:resume() check() assert(changes.resync)
c:delete(1) ref[1]=nil check()
math.randomseed(23)
for i=1,150 do
    db:transaction(function()
        for _=1,3 do
            local id=math.random(40)
            if ref[id] and math.random(6)==1 then ref[id]=nil c:delete(id)
            else
                local r=row(id,math.random(24))
                r.account=math.random(3)==1 and 2 or 1
                if ref[id] then c:update(id,r) else c:insert(r) end
                ref[id]=r
            end
        end
    end)
    check()
end
local invalid
local sparse=c:where("account",9):orderBy("time"):where("unread",true):take(1):requireBounded(1)
local s=sparse:subscribe(function(e) invalid=e end)
c:insert({id=123,time=1,account=9,unread=false})
db:dispatch()
assert(s.paused and invalid.resync and invalid.code=="PERSIST.BUDGET")
s:close() badge:close() db:close()
assert(sub.closed)
print("PASS live windows",arg[1])
