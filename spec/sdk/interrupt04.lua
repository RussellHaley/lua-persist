-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Exit without invoking Lua finalizers in the middle of a dirty transaction.
local p=require("persist")
local mode,path=arg[1],arg[2]
local db=p.open(path,{provider="tree",dirtyPages=16})
local c=declare(db,"records")
local function fill(i,r)
    if mode=="atomic" and i==390 or mode=="job" and i==95 then os.exit(81,false) end
    r.id,r.body=i,string.rep("a",1024)
end
if mode=="atomic" then
    c:insertMany(400,fill)
elseif mode=="job" then
    assert(c:count()==0 and #db:pending()==0)
    c:insertMany(400,fill,{job=true,chunkSize=40})
else
    local pending=db:pending()
    assert(#pending==1 and pending[1].completed==80 and c:count()==80)
    assert(c:insertMany(400,fill,{job=pending[1].id})==400)
    assert(c:count()==400 and #db:pending()==0)
    for i=1,400 do assert(c:get(i).body==string.rep("a",1024)) end
    db:close()
    print("PASS process exit during atomic spill and progressive chunk")
end
