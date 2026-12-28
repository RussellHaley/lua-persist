-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
dofile("spec/rc3/setup.lua")
local p=require("persist")
local ok,e=p.tryOpen(arg[1],{provider="lmdb",mapBytes=-1})
assert(not ok and e.category=="capacity" and e.phase=="open")
local function test(which,category,phase,certainty)
    local d=p.open(arg[1]..which,{provider="lmdb",mapBytes=1048576})
    local c=declare(d,"events",{indexes={"peer"}})
    local function execute()
        if which=="conflict" then c:deleteIf(7,1) end
        if which=="plan" then return c:where("x",1):requireIndex():count() end
        if which=="busy" then error("PERSIST.BUSY") end
        d:transaction(function()
            local t=d.writer
            local put=t.put
            if which=="index" then
                t=setmetatable({put=function(_,k,v)
                    if k:sub(1,1)=="x" then error("secret/name PERSIST.IO") end
                    put(d.real,k,v)
                end,get=function(_,k) return d.real:get(k) end},{})
                d.real=d.writer d.writer=t
            end
            c:insert({id=1,peer=1})
        end)
    end
    if which=="publish" then d._publish=function() error("secret/name") end end
    if which=="unknown" or which=="commit" then
        local env=d.env
        d.env={begin=function(_,w)
            local tx=env:begin(w)
            return {get=function(_,k) return tx:get(k) end,put=function(_,k,v) tx:put(k,v) end,
                abort=function() tx:abort() end,commit=function() if which=="unknown" then tx:commit() end error("PERSIST.IO") end}
        end,close=function() env:close() end}
    end
    local pass,f=d:attempt(execute)
    assert(not pass and f.category==category and f.phase==phase and f.certainty==certainty,
        which.." "..tostring(f.category).." "..tostring(f.phase))
    assert(f.reconcile==(certainty=="unknown" or certainty=="committed"))
    d:close()
    d=p.open(arg[1]..which,{provider="lmdb"})
    assert((declare(d,"events",{indexes={"peer"}}):get(1)~=nil)==(which=="unknown" or which=="publish"))
    d:close()
end
local t=clock_ns()
test("busy","busy","read","none")
test("conflict","conflict","mutation","aborted")
test("plan","plan","read","none")
test("index","io","index","aborted")
test("commit","unknown","commit","unknown")
test("unknown","unknown","commit","unknown")
test("publish","other","publish","committed")
local d=p.open(arg[1],{provider="lmdb",mapBytes=65536})
local c=declare(d,"events")
local success,err=d:attempt(function()
    c:insertMany(100,function(i,r) r.id=i r.body=("a"):rep(1024) end)
end)
assert(not success and err.category=="capacity" and err.certainty=="aborted" and c:count()==0)
d:close()
usage(0,0)
print("PASS",clock_ns()-t)
