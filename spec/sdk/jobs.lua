-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Use a disposable file path supplied by the test runner.
local p=require("persist")
local jobs=require("persist.jobs")
local path=assert(arg[1],"disposable store path required")
local opts={provider="file"}
local db=p.open(path,opts)
local c=declare(db,"jobs")
local function fails(code,fn)
    local ok,err=pcall(fn)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
local id=jobs.newJob(db)
local other=jobs.newJob(db)
assert(id~=other and jobs.status(db,id).status=="reserved")
assert(jobs.pending(db,1)[1].id==id)
assert(jobs.pending(db,1,id)[1].id==other)
local events={}
local function step(s,n)
    local last=s.completed
    local amount=math.min(n,5-last)
    for i=1,amount do c:insert({id=last+i}) end
    s.completed=last+amount
    s.examined=s.completed
    s.lastKey=s.completed
    return s.completed==5
end
local function progress(event)
    events[#events+1]=event.status
    if event.status=="running" then error("stop") end
end
local errors=0
local ok=pcall(jobs.run,c,"insertMany",{total=5},
    {job=id,chunkSize=2,source="fixture",onProgress=progress,onError=function() errors=errors+1 end},step)
assert(not ok and errors==1 and events[1]=="started" and events[2]=="running")
assert(jobs.status(db,id).completed==2 and c:get(2) and not c:get(3))
db:close()
db=p.open(path,opts)
c=declare(db,"jobs")
fails("JOB_MISMATCH",function()
    jobs.run(c,"insertMany",{total=6},{job=id,source="fixture"},step)
end)
local total,returned=jobs.run(c,"insertMany",{total=5},
    {job=id,chunkSize=2,source="fixture"},step)
assert(total==5 and returned==id and c:get(5) and jobs.status(db,id).status=="completed")
assert(#jobs.pending(db,10)==1 and jobs.pending(db,10)[1].id==other)
assert(jobs.abandon(db,other).status=="abandoned" and #jobs.pending(db,10)==0)
fails("JOB_STATE",function() jobs.abandon(db,id) end)
local stale=jobs.newJob(db)
local function broken(s)
    c:insert({id=20})
    s.completed=1
    error("rollback")
end
assert(not pcall(jobs.run,c,"insertMany",{total=1},{job=stale},broken))
assert(not c:get(20) and jobs.status(db,stale).completed==0)
jobs.abandon(db,stale)
stale=jobs.newJob(db)
local function partial(s)
    c:insert({id=21})
    s.completed,s.examined=1,1
    return false
end
assert(not pcall(jobs.run,c,"insertMany",{total=2},
    {job=stale,chunkSize=1,onProgress=function(e)
        if e.status=="running" then error("stop") end
    end},partial))
c:insert({id=30})
fails("STALE",function() jobs.run(c,"insertMany",{total=2},{job=stale},partial) end)
jobs.abandon(db,stale)
-- The public API may record application settings in the started callback.
local public=db:newJob()
local stopped=false
local ok,err=db:attempt(function()
    return c:updateMany(c:where("marked",false),function() return {marked=true} end,{job=public})
end)
-- A missing field does not equal false, so exercise an unfiltered query instead.
assert(ok)
public=db:newJob()
ok,err=db:attempt(function()
    return c:updateMany(c,function(row) return {marked=true} end,
        {job=public,chunkSize=2,onProgress=function(event)
            if event.status=="started" then c:insert({id=40}) end
            if event.status=="running" then stopped=true error("stop") end
        end})
end)
assert(not ok and stopped and db:jobStatus(public).completed==2)
ok,err=db:attempt(function()
    return c:updateMany(c,function(row) return {marked=true} end,{job=public,chunkSize=2})
end)
assert(ok and err>2 and db:jobStatus(public).status=="completed")
local foreign=p.open(path.."-other",opts)
declare(foreign,"jobs")
foreign:newJob()
fails("JOB_MISSING",function() foreign:jobStatus(public) end)
foreign:close()
db:close()
local volatile=p.open(nil,{provider="memory"})
fails("DENIED",function() jobs.newJob(volatile) end)
volatile:close()
print("PASS durable jobs")
