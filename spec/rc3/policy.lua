-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
dofile("spec/rc3/setup.lua")
local p=require("persist")
local raw=require("persist.providers.lmdb")
local epoch,allowed,puts="operator-1",true,0
local provider={}
function provider.open(path,opts)
    local h=raw.open(path,opts)
    local env={}
    function env:authority() return epoch end
    function env:authorize(r)
        if r.collection~="sequence" then return false end
        if r.index~="id" and (r.index~="seq" or #r.fields~=1 or r.fields[1]~="seq") then return false end
        if r.operation=="writeIndex" then return allowed and r.types.seq=="integer" end
        if r.operation=="iterate" then return r.budget and r.budget<=64 or false end
        if r.operation=="project" then return r.projection=="id" end
        return r.operation~="point"
    end
    function env:begin(write)
        local t=h:begin(write)
        return {get=function(_,k) local v=t:get(k) if v then return records.open(k,v) end end,
            put=function(_,k,v) puts=puts+1 t:put(k,records.seal(k,v)) end,
            seek=function(_,...) local k,v=t:seek(...) if k then return k,records.open(k,v) end end,
            cursor=function(_,...) local it=t:cursor(...) return function()
                local k,v=it() if k then return k,records.open(k,v) end end end,
            del=function(_,k) t:del(k) end,abort=function() t:abort() end,commit=function() t:commit() end}
    end
    function env:close() h:close() end
    return env
end
local d=p.open(arg[1],{provider=provider,mapBytes=4194304})
local function deny(fn)
    local ok,e=d:attempt(fn)
    assert(not ok and (e.category=="denied" or e.category=="schema"),e.category)
end
for _,index in ipairs({"name","peer",{name="seq",fields={"seq","peer"}}}) do
    deny(function() declare(d,"sequence",{indexes={index}}) end)
end
assert(puts==0)
local c=declare(d,"sequence",{indexes={"seq"}})
c:insertMany(50,function(i,r) r.id=i r.seq=i end)
local before=puts
deny(function() c:insert({id=56,seq='private'}) end)
allowed=false
deny(function() c:update(1,{seq=9}) end)
deny(function() c:insert({id=55,seq=55}) end)
assert(puts==before)
deny(function() c:getMany({1}) end)
deny(function() c:orderBy("seq"):select("id"):page(3) end)
local q=c:orderBy("seq"):select("id"):requireBounded(20)
deny(function() q:select("peer"):page(3) end)
deny(function() declare(d,"sequence",{indexes={"peer"}}) end)
assert(q:between("seq",61,65):page(3).rows[1]==nil)
assert(q:orderByDescending("seq"):page(3).rows[1]==50)
local a=q:page(12)
local b=q:after(a.next):page(12)
assert(q:before(b.previous):page(12).rows[1]==1)
for i=1,100 do local t=clock_ns() assert(q:page(12).rows[12]==12) record_time(i,clock_ns()-t) end
finish_time("scoped",100)
local observer=q:subscribe(function() error("stale delivery") end,{mode="invalidate",initial=true})
epoch="operator-2"
d:dispatch()
assert(observer.closed and d.errors[1].code=="PERSIST.DENIED")
deny(function() q:after(a.next):page(12) end)
d:close()
usage(0,0)
print("PASS",puts)
