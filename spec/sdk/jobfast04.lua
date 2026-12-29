-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Use a disposable file path. Script native pressure through the transaction
-- interface so the controller and durable state can be tested deterministically.
local p=require("persist")
local codec=require("persist.codec")
local path=assert(arg[1],"disposable store path required")
local function open(suffix,limits)
    local db=p.open(path..suffix,{provider="file",layout="binary",notifications=limits})
    return db,declare(db,"rows",{slot=1,fields={{"value","integer"}}})
end
local function monitor(db,pressure,afterCommit)
    local start=db.env.begin
    local counts={puts=0,deletes=0,probes=0,samples=0}
    function db.env:begin(write)
        local t=start(self,write)
        if not write then return t end
        local put,del,commit=t.put,t.del,t.commit
        local raw
        function t:put(key,value)
            if key:sub(1,13)=="!job:pending:" then counts.puts=counts.puts+1 end
            if key:sub(1,12)=="!job:record:" then raw=value end
            return put(self,key,value)
        end
        function t:del(key)
            if key:sub(1,13)=="!job:pending:" then counts.deletes=counts.deletes+1 end
            return del(self,key)
        end
        if pressure then
            function t:pressure()
                counts.probes=counts.probes+1
                if raw then counts.samples=counts.samples+1 end
                return pressure(raw and counts.samples or 0)
            end
        end
        if afterCommit then
            function t:commit()
                commit(self)
                if raw then afterCommit(codec.decode(raw)) end
            end
        end
        return t
    end
    return counts
end
local function fill(i,r) r.id,r.value=i,i end
local function collect()
    local last,chunks=0,{}
    return chunks,function(e)
        if e.status=="running" or e.status=="completed" then
            chunks[#chunks+1]=e.examined-last
            last=e.examined
        end
    end
end
local function expect(chunks,want)
    local actual=table.concat(chunks,",")
    assert(actual==want,actual)
end

local db,c=open("-adaptive")
local counts=monitor(db,function(i) return 12,32,i==3 or i==4 end)
local chunks,progress=collect()
local n,id=c:insertMany(440,fill,{job=true,onProgress=function(e)
    assert(db:jobStatus(e.id).revision==e.revision)
    assert(#db:pending()==(e.status=="completed" and 0 or 1))
    progress(e)
end})
assert(n==440 and c:count()==440)
expect(chunks,"40,60,90,90,45,45,45,25")
assert(counts.puts==1 and counts.deletes==1 and counts.samples==7)
local rev=db.revision
assert(c:insertMany(440,function() error("completed job replayed") end,{job=id})==440)
assert(db.revision==rev)
db:close()

db,c=open("-headroom")
c:insertMany(10000,fill)
monitor(db,function(i) return i==10 and 30 or 8,32,false end)
chunks,progress=collect()
assert(c:updateMany(c,function(r)
    assert(r.value==r.id)
    return {value=-r.value}
end,{job=true,onProgress=progress})==10000)
expect(chunks,"40,60,90,135,202,303,454,681,1021,1531,1224,1836,2000,423")
db:close()
db,c=open("-headroom")
local verified=0
c:each(function(r)
    assert(r.value==-r.id)
    verified=verified+1
end)
assert(verified==10000 and #db:pending()==0)
db:close()

db,c=open("-explicit")
counts=monitor(db,function() error("explicit chunk sampled pressure") end)
chunks,progress=collect()
assert(c:insertMany(139,fill,{job=true,chunkSize=51,onProgress=progress})==139)
expect(chunks,"51,51,37")
assert(counts.puts==1 and counts.deletes==1 and counts.probes==0)
chunks,progress=collect()
assert(c:updateMany(c,function(r) return {value=-r.value} end,
    {job=true,chunkSize=51,onProgress=progress})==139)
expect(chunks,"51,51,37")
assert(counts.puts==2 and counts.deletes==2 and counts.probes==0)
db:close()

db,c=open("-disabled")
counts=monitor(db,function() return nil end)
chunks,progress=collect()
assert(c:insertMany(95,fill,{job=true,onProgress=progress})==95)
expect(chunks,"40,40,15")
assert(counts.probes==1 and counts.samples==0)
db:close()

db,c=open("-reactions",{maxChanges=7,maxWrites=5,residentChanges=3,maxReactionItems=2})
monitor(db,function() return 12,32,false end)
chunks,progress=collect()
assert(c:insertMany(7,fill,{job=true,onProgress=progress})==7)
expect(chunks,"3,3,1")
local hits=0
local sub=c:subscribe(function() hits=hits+1 end,{mode="invalidate"})
chunks,progress=collect()
assert(c:updateMany(c,function(r) return {value=r.value} end,{job=true,onProgress=progress})==0)
expect(chunks,"5,2")
assert(db:dispatch()==0 and hits==0)
local changes=0
db:reaction("watched",{watch=c,writes={},run=function(event)
    assert(#event.items<=2)
    changes=changes+#event.items
end})
chunks,progress=collect()
assert(c:updateMany(c,function(r) return {value=-r.value} end,{job=true,onProgress=progress})==7)
expect(chunks,"2,2,2,1")
assert(db:dispatch()==5 and changes==7 and hits==1)
sub:close()
db:close()

db,c=open("-resume")
counts=monitor(db,nil)
id=db:newJob()
local fail
local ok,err=pcall(c.insertMany,c,8,fill,{job=id,chunkSize=3,onProgress=function(e)
    if e.status=="running" then error("stop after checkpoint") end
end,onError=function(e) fail=e end})
assert(not ok and tostring(err):find("stop after checkpoint",1,true))
assert(fail.resumable and fail.completed==3 and counts.puts==1 and counts.deletes==0)
db:close()
db,c=open("-resume")
assert(db:pending()[1].id==id and db:jobStatus(id).completed==3)
assert(c:insertMany(8,fill,{job=id,chunkSize=2})==8 and c:count()==8 and #db:pending()==0)
id=db:newJob()
ok,err=pcall(c.insertMany,c,1,function() error("abandoned job ran") end,
    {job=id,onProgress=function(e)
        if e.status=="started" then db:abandon(e.id) end
    end})
assert(not ok and tostring(err):find("PERSIST.STALE",1,true))
assert(db:jobStatus(id).status=="abandoned" and #db:pending()==0)
db:close()

db,c=open("-unknown")
id=db:newJob()
monitor(db,nil,function(s)
    if s.completed>0 then error("PERSIST.IO") end
end)
ok=pcall(c.insertMany,c,8,fill,{job=id,chunkSize=3,onError=function(e) fail=e end})
assert(not ok and fail.id==id and fail.certainty=="unknown" and not fail.resumable)
db:close()
db,c=open("-unknown")
assert(db:pending()[1].id==id and c:count()==3)
assert(c:insertMany(8,fill,{job=id})==8 and c:count()==8 and #db:pending()==0)
db:close()
print("PASS adaptive chunks, checkpoint traffic, notifications and recovery")
