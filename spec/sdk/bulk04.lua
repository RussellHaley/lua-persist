-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local provider,path=arg[1],arg[2]
local durable=provider~="memory"
local opts={provider=provider,layout="binary",journal=durable,compactJournal=durable,
    notifications={residentChanges=12}}
if provider=="mapped" or provider=="tree" then opts.memory={base=16*4096,max=24*4096} end
local schema={slot=1,fields={{"value","integer"},{"label","bytes"}},indexes={"value"}}
local db,c,events,total
local function open()
    db=p.open(path,opts)
    c=declare(db,"records",schema)
    if durable then
        db:reaction("stream",{version=1,stream=true,watch=c,writes={},run=function(event)
            local n,previous=0,0
            for x in event:changes() do
                assert(x.id>previous)
                n,previous=n+1,x.id
            end
            assert(n==event.count)
            total=total+n
        end})
        if db.blocked then db:resumeReactions() end
    end
end
total=0
open()
local function fill(i,r) r.id,r.value,r.label=i,i%3,"hello" end
assert(c:insertMany(300,fill)==300)
if durable then
    db:close()
    open()
    assert(db:dispatch()==1 and total==300)
end
local rev=db.revision
db:transaction(function()
    for i=1,300 do c:update(i,{value=10}) end
    for i=1,300 do c:update(i,{value=i%3}) end
end)
assert(db.revision==rev and db:dispatch()==0)
local draft=c:edit(1)
draft.label="new"
assert(not pcall(db.transaction,db,function()
    p.save(draft)
    assert(p.isDirty(draft))
    error("rollback")
end))
assert(p.isDirty(draft) and c:get(1).label=="hello")
db:transaction(function()
    p.save(draft)
    draft.label="second"
    p.save(draft)
    draft.label="pending"
end)
assert(p.isDirty(draft) and c:get(1).label=="second")
p.revert(draft)
assert(draft.label=="second")
db:dispatch()
assert(c:updateMany(c:where("value",1),function() return {value=7} end)==100)
assert(c:where("value",7):count()==100)
db:dispatch()
assert(not pcall(db.transaction,db,function()
    c:updateMany(c,function() return {value=99} end)
    error("abort")
end))
assert(c:where("value",99):count()==0)
if durable then
    local id=db:newJob()
    local function patch(r) return {value=r.value+1} end
    local fail
    assert(not pcall(c.updateMany,c,c,patch,{job=id,chunkSize=25,onProgress=function(e)
        if e.status=="running" then error("simulate interruption") end
    end,onError=function(e) fail=e end}))
    assert(fail.id==id and fail.completed==25)
    db:close()
    open()
    assert(db:pending()[1].id==id)
    assert(c:updateMany(c,patch,{job=id,chunkSize=25})==300)
    assert(#db:pending()==0 and db:jobStatus(id).status=="completed")
    assert(c:updateMany(c,patch,{job=id})==300)
    for i=1,300 do assert(c:get(i).value==(i%3==1 and 8 or i%3+1)) end
    db:dispatch(30)
    assert(#db.errors==0)

    -- Larger unobserved job chunks share an absent before-image. Revisit a
    -- previous insert, then force promotion to transaction-private storage.
    do
        local imports=declare(db,"imports",{slot=5,fields={{"value","integer"}}})
        local function fill(i,row)
            if i==3 then
                imports:delete(1)
                imports:update(2,{value=22})
            end
            row.id,row.value=i,i
        end
        assert(imports:insertMany(145,fill,{job=true,chunkSize=145})==145)
        assert(imports:count()==144 and not imports:get(1) and imports:get(2).value==22)
        assert(imports:get(145).value==145)
    end
end
db:close()
print("PASS bulk revision, draft, stream and jobs",provider)
