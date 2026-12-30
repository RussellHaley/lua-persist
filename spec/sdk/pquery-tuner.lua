package.cpath="./build/?.so;"..package.cpath
local persist=require("persist")
local tuner=require("persist.tuner")
local provider,path,layout,csvPath=table.unpack(arg)
local profile=tuner.new({minExecutions=1})
local opts={provider=provider,layout=layout,tuner=profile}
local db=persist.open(path,opts)
local function create(name,slot,fields,indexes)
    local schema={indexes=indexes}
    if layout=="binary" then schema.slot,schema.fields=slot,fields end
    return db:create(name,schema)
end
local definition={{"groupId","integer"},{"state","bytes"},{"mirrorGroup","integer"}}
local groups=create("groups",1,{{"name","bytes"}})
local entries=create("entries",2,definition,{"groupId"})
local active="synthetic-active-value"
db:transaction(function()
    for i=1,4 do groups:insert({id=i,name="group "..i}) end
    for i,group in ipairs({1,1,2,2,4}) do
        entries:insert({id=i,groupId=group,mirrorGroup=group,state=i%2==1 and i<5 and active or "idle"})
    end
end)

local forward=entries:where("groupId",groups)
local rows,stats=forward:withStats():toTable()
assert(#rows==5 and stats.visited==5 and stats.relatedProbes==3 and stats.relatedCacheHits==2)
local negative=entries:whereNot("groupId",groups)
assert(#negative:toTable()==0)
if layout=="binary" then assert(negative:count()==0) end
assert(entries:whereNot("state",active):count()==3)

local function absence(outer,inner)
    return outer:whereNot("id",inner:where("state",active),"groupId"):select("id")
end

local compound=absence(groups,entries)
assert(compound:explain().fallback=="PERSIST.NO_INDEX")
local ok,err=pcall(compound.toTable,compound)
assert(not ok and tostring(err):find("PERSIST.NO_INDEX",1,true))
local scalar=groups:where("id",entries,"mirrorGroup")
ok,err=pcall(scalar.toTable,scalar)
assert(not ok and tostring(err):find("PERSIST.NO_INDEX",1,true))

local snapshot=profile:snapshot()
assert(snapshot.droppedQueries==0)
local seen={}
local missing
for _,query in ipairs(snapshot.queries) do
    if #((query.related) or {})==1 then
        local shape=query.related[1]
        if query.collection=="entries" then
            assert(shape.collection=="groups" and shape.localField=="groupId" and shape.relatedField=="id")
            assert(shape.strategy=="get" and shape.index=="id")
            if query.path=="bitmapCount" then
                assert(shape.negative and query.visited==5 and query.returned==0)
                assert(query.relatedProbes==0 and query.relatedCacheHits==0)
                assert(query.bitmapRows==4 and query.bitmapBytes>0)
                seen.bitmap=true
            else
                assert(query.relatedProbes==3 and query.relatedCacheHits==2 and query.bitmapRows==nil)
                seen[shape.negative and "absence" or "presence"]=true
            end
        elseif shape.relatedField=="groupId" then
            assert(shape.negative and shape.missingIndex and shape.index==false and shape.strategy=="seek")
            assert(query.missingRelatedIndex==1 and query.visited==false)
            assert(query.relatedProbes==nil and #query.equality==0 and #shape.conditions==1)
            assert(shape.conditions[1]=="state")
            missing=query
        end
    elseif query.unequal then
        assert(query.unequal[1]=="state" and #query.equality==0 and query.relatedProbes==nil)
        seen.unequal=true
    end
end
assert(seen.presence and seen.absence and seen.unequal and missing)
assert((seen.bitmap==true)==(layout=="binary"))
for _,record in ipairs(snapshot.queries) do
    assert(not require("persist.codec").encode(record):find(active,1,true),"predicate value in telemetry")
end

local recommendations={}
for _,candidate in ipairs(profile:recommend()) do
    assert(candidate.collection=="entries" and candidate.committedRows==5)
    assert(candidate.status=="needs replay" and candidate.missingRelatedIndex==1)
    recommendations[candidate.definition.field or "compound"]=candidate
end
assert(recommendations.mirrorGroup.name=="mirrorGroup")
local request=assert(recommendations.compound)
assert(table.concat(request.definition.fields,",")=="groupId,state")

if provider=="tree" then
    local index=require("persist.index")
    for _,candidate in ipairs({recommendations.mirrorGroup,request}) do
        local job=index.start(db,{operation=candidate.operation,collection=candidate.collection,
            name=candidate.name,definition=candidate.definition})
        while not job.done do
            job=index.step(db,{rows=4,bytes=8192})
            assert(not job.paused,job.reason)
        end
        assert(job.published and job.verified==5)
    end
    assert(db:syncAndClose())
    db=persist.open(path,opts)
    groups,entries=db:collection("groups"),db:collection("entries")
    local indexed=groups:where("id",entries,"mirrorGroup"):select("id")
    assert(indexed:explain().related[1].index==recommendations.mirrorGroup.name)
    assert(table.concat(indexed:toTable(),",")=="1,2,4")
else
    entries=create("indexedEntries",3,definition,{{name=request.name,fields=request.definition.fields}})
    db:transaction(function()
        for i,group in ipairs({1,1,2,2,4}) do
            entries:insert({id=i,groupId=group,mirrorGroup=group,state=i%2==1 and i<5 and active or "idle"})
        end
    end)
end

profile:reset()
local q=absence(groups,entries):withStats()
assert(q:explain().related[1].index==request.name)
local page=q:page(2,{maxCandidates=1})
assert(#page.rows==0 and page.next and page.stats.visited==1 and page.stats.relatedProbes==1)
local ids={}
while page.next do
    page=q:after(page.next):page(2,{maxCandidates=1})
    if page.rows[1] then ids[#ids+1]=page.rows[1] end
end
assert(table.concat(ids,",")=="3,4")
snapshot=profile:snapshot()
assert(snapshot.droppedQueries==0 and #snapshot.queries==1 and #profile:recommend()==0)
local replay=snapshot.queries[1]
assert(replay.path=="page" and replay.executions==5 and replay.maxCandidates==1)
assert(replay.visited==4 and replay.returned==2 and replay.relatedProbes==4 and replay.relatedCacheHits==0)
assert(replay.boundedPages==5 and replay.emptyContinuationPages==2)
assert(replay.related[1].index==request.name and replay.related[1].strategy=="seek")

if csvPath then
    assert(provider=="tree","CSV replay requires the persist.index offline build")
    local output=assert(io.open(csvPath,"w"))
    assert(output:write("group,trial,arm,armLabel,index,probeReads,visits,returned,relatedProbes,"
        .."relatedCacheHits,boundedPages,emptyContinuationPages,missingRelatedIndex,catalog,catalogScope,catalogDetail,parity\n"))
    assert(output:write("Synthetic relationship replay,1,current,Missing related index,,,,,,,,,",
        missing.missingRelatedIndex,",accepted,Disposable Standard store,Related lookup reported PERSIST.NO_INDEX,unchecked\n"))
    assert(output:write(table.concat({"Synthetic relationship replay",1,"compound","Replayed compound index",
        replay.related[1].index,replay.executions,replay.visited,replay.returned,replay.relatedProbes,
        replay.relatedCacheHits,replay.boundedPages,replay.emptyContinuationPages,0,
        "accepted","Disposable Standard store","Offline index verified and store reopened","unchecked"},","),"\n"))
    assert(output:close())
end
db:close()
print("PASS PQuery tuner",provider,layout,"related index advice and empty bounded continuations")
