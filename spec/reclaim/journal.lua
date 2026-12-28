-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua"
local p=require("persist")
local path=arg[1]
local function open()
    local d=p.open(path,{provider="tree",compression="lz4",mergeLeaves=true,journal=true,compactJournal=true})
    local c=declare(d,"queue")
    local m=declare(d,"messages")
    d:reaction("run",{watch=c,writes={},version=1,run=function(event)
        assert(not pcall(d.compactStep,d))
        assert(#event.items==1 and event.items[1].id==7)
    end})
    return d,c,m
end
local d,c,m=open()
m:insertMany(90,function(i,r) r.id=i r.body=string.rep("data"..i,100) end)
c:insert({id=7})
d:transaction(function() for i=2,89 do m:delete(i) end end)
local calls=0
local sub=m:take(2):subscribe(function() calls=calls+1 end)
local rev=d.revision
for i=1,100 do if d:compactStep(1) then break end assert(i<100) end
assert(d.revision==rev and #d.queue==1 and calls==0)
sub:close()
d:close()
d,c,m=open()
assert(d:resumeReactions()==1 and d:dispatch()==1 and #d.errors==0)
assert(m:count()==2 and m:get(90) and m:get(1))
d:close()
d=open()
assert(d:resumeReactions()==0)
d:close()
print("PASS pending durable reaction across compaction")
