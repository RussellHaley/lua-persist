local persist=require("persist")
local tuner=require("persist.tuner")

local provider,path=arg[1] or "memory",arg[2]
local profile=tuner.new({maxShapes=12,maxCollections=4})
local options={provider=provider,layout="binary",tuner=profile}
local db=persist.open(path,options)
local items=db:create("messages",{slot=1,indexes={"stamp"},
    fields={{"peer","bytes"},{"stamp","integer"},{"note","bytes","optional"}}})
local tags=db:create("tags",{slot=2,fields={{"name","bytes"}}})
assert(db:transaction(function(tx)
    for id=1,128 do
        tx.messages:insert({id=id,peer=id%8==1 and "private-a" or "private-b",stamp=id})
    end
    tx.tags:insert({id=1,name="private-c"})
    return true
end))
assert(db:transaction(function() return true end))
local ok=pcall(db.transaction,db,function(tx)
    tx.messages:delete(1)
    error("private-abort")
end)
assert(not ok and items:get(1))
assert(items:insertMany(3,function(i,row)
    row.id,row.peer,row.stamp=128+i,"private-b",128+i
end)==3)
local function equality(c) return c:where("peer","private-a") end
local function ordered(c) return equality(c):orderByDescending("stamp"):take(4) end
local function ranged(c) return equality(c):between("stamp",65,123):take(4) end
local function ids(rows)
    local values={}
    for i,row in ipairs(rows) do values[i]=row.id end
    return table.concat(values,",")
end

local expected={}
for i=1,3 do
    expected.scalar=ids(equality(items):toTable())
    expected.compound=ids(ordered(items):toTable())
    expected.range=ids(ranged(items):toTable())
    local success,err=pcall(function() return tags:orderBy("name"):first() end)
    assert(not success and tostring(err):match("PERSIST%.NO_ORDER_INDEX"))
    assert(items:where(function(row) return row.peer=="private-a" end):count()==16)
end
assert(expected.scalar=="1,9,17,25,33,41,49,57,65,73,81,89,97,105,113,121")
assert(expected.compound=="121,113,105,97" and expected.range=="65,73,81,89")
assert(#items:orderByDescending("stamp"):take(4):toTable()==4)
assert(items:where("stamp",128):first().id==128)

local snap=profile:snapshot()
assert(snap.transactions.committed>=1 and snap.transactions.aborted==1 and snap.transactions.empty==1)
assert(snap.transactions.unknown==0 and snap.writes.messages==131 and snap.writes.tags==1)
local function noValues(value)
    if type(value)=="table" then
        for k,v in pairs(value) do noValues(k) noValues(v) end
    elseif type(value)=="string" then
        assert(not value:find("private-",1,true))
    end
end
noValues(snap)
if provider=="tree" then
    local paths={}
    for _,q in ipairs(snap.queries) do paths[q.path]=q end
    assert(paths.lookup.index=="stamp" and paths.lookup.visited==false and paths.lookup.returned==1)
    assert(paths.window.index=="stamp" and paths.window.visited==false and paths.window.returned==4)
end
local picks=profile:recommend()
noValues(picks)
assert(#picks==3 and picks[1].collection=="tags" and picks[1].missingIndex==3 and picks[1].visited==false)
local scalar,compound
for _,r in ipairs(picks) do
    assert(r.status=="needs replay" and r.score==nil)
    if r.collection=="messages" then
        assert(r.committedRows==131 and r.writeCountsComplete)
        if r.definition.fields then compound=r else scalar=r end
    end
end
assert(scalar.definition.field=="peer" and scalar.executions==3)
assert(table.concat(compound.definition.fields,",")=="peer,stamp" and compound.executions==6)
assert(scalar.visited==393 and compound.discarded>0)

local function replayDecision(evidence,budget,weight)
    local results=profile:recommend({policy={maxExtraBytes=budget,readNsPerExtraByte=weight},
        replay={evidence}})
    for _,r in ipairs(results) do
        if r.name==scalar.name then return r,results end
    end
    error("Missing scalar candidate")
end

local evidence={collection=scalar.collection,definition=scalar.definition,
    reads={{calls=10,samples=4,beforeNs=1000,afterNs=200}},
    writes={{calls=20,samples=2,beforeBytes=800,afterBytes=1000}}}
local decision,ranked=replayDecision(evidence,2000,0.5)
assert(decision.status=="recommend" and decision.readNsSaved==2000
    and decision.extraWriteBytes==2000 and decision.score==1000)
assert(ranked[1]==decision and ranked[2].status=="needs replay")
assert(replayDecision(evidence,1999,0.5).status=="over write budget")
assert(replayDecision(evidence,2000,1).status=="insufficient gain")
local compoundReplay={collection=compound.collection,definition=compound.definition,
    reads={{calls=10,samples=4,beforeNs=2000,afterNs=400}},writes={}}
ranked=profile:recommend({policy={maxExtraBytes=2000,readNsPerExtraByte=0.5},
    replay={evidence,compoundReplay}})
assert(ranked[1].name==compound.name and ranked[1].score==4000)
assert(ranked[2].name==scalar.name and ranked[2].score==1000)
assert(profile:recommend()[1].status=="needs replay")


evidence.writes=nil
assert(replayDecision(evidence,2000,0.5).status=="needs replay")
evidence.writes={}
assert(replayDecision(evidence,0,0).status=="recommend")
evidence.reads[1].afterNs=nil
assert(replayDecision(evidence,0,0).status=="needs replay")
evidence.reads[1].afterNs=math.huge
local validCost,costError=pcall(replayDecision,evidence,0,0)
assert(not validCost and tostring(costError):match("PERSIST%.TUNER_REPLAY"))

local function measured(snapshot,kind)
    for _,q in ipairs(snapshot.queries) do
        if q.collection=="messages" and q.equality[1]=="peer" then
            if kind=="scalar" and #q.order==0 or kind=="compound" and q.order[1]=="stamp" and not q.range
                or kind=="range" and q.range then
                return q.visited//q.measured,q.path,q.index
            end
        end
    end
end
local baseline={}
for kind in pairs(expected) do baseline[kind]=measured(snap,kind) end

if provider=="tree" then
    local index=require("persist.index")
    db:close()
    -- Fork the seed before any index maintenance or measured transaction.
    local baselinePath=path.."-replay-baseline"
    local source=assert(io.open(path,"rb"))
    local destination=assert(io.open(baselinePath,"wb"))
    assert(destination:write(assert(source:read("a"))))
    assert(source:close())
    assert(destination:close())

    local replayOptions={provider=provider,layout="binary"}
    db=persist.open(path,replayOptions)
    local function build(r)
        local state=index.start(db,{operation=r.operation,collection=r.collection,name=r.name,definition=r.definition})
        local steps=0
        while not state.done do
            state=index.step(db,{rows=8,bytes=4096})
            steps=steps+1
            assert(not state.paused and steps<100,state.reason)
        end
        assert(state.published and state.verified==131 and not index.status(db))
    end
    build(scalar)
    db:close()
    local readSamples,writeSamples=64,2
    local function probe(store)
        local c=store:collection("messages")
        local query=equality(c)
        assert(ids(query:toTable())==expected.scalar)
        local count=0
        local start=os.clock()
        for _=1,readSamples do count=count+query:count() end
        local cpuNs=(os.clock()-start)*1e9
        assert(count==16*readSamples)
        local before=store:cacheStats().bytes
        c:update(1,{peer="private-c"})
        c:update(1,{peer="private-a"})
        local bytes=store:cacheStats().bytes-before
        assert(ids(query:toTable())==expected.scalar)
        return cpuNs,bytes
    end
    local control=persist.open(baselinePath,replayOptions)
    local beforeNs,beforeBytes=probe(control)
    control:close()
    db=persist.open(path,replayOptions)
    local afterNs,afterBytes=probe(db)
    local writeDelta=afterBytes-beforeBytes
    assert(writeDelta>0)
    local measuredReplay={collection=scalar.collection,definition=scalar.definition,
        reads={{calls=readSamples,samples=readSamples,beforeNs=beforeNs,afterNs=afterNs}},
        writes={{calls=writeSamples,samples=writeSamples,beforeBytes=beforeBytes,afterBytes=afterBytes}}}
    local below=replayDecision(measuredReplay,writeDelta-1,0)
    local at=replayDecision(measuredReplay,writeDelta,0)
    assert(below.status=="over write budget" and below.extraWriteBytes==writeDelta)
    assert(at.status=="recommend" and at.extraWriteBytes==writeDelta and at.readNsSaved>0)
    print(("PASS tuner write budget %d -> %d bytes, cutoff %d"):format(beforeBytes,afterBytes,writeDelta))

    build(compound)
    db:close()
    db=persist.open(path,options)
    items=db:collection("messages")
    profile:reset()
    assert(ids(equality(items):toTable())==expected.scalar)
    assert(ids(ordered(items):toTable())==expected.compound)
    assert(ids(ranged(items):toTable())==expected.range)
    snap=profile:snapshot()
    for _,kind in ipairs({"scalar","compound","range"}) do
        local visits,_,name=measured(snap,kind)
        assert(visits<baseline[kind] and name==(kind=="scalar" and scalar.name or compound.name))
        print(("PASS tuner %s visited %d -> %d"):format(kind,baseline[kind],visits))
    end
end
db:close()

local limited=tuner.new({maxShapes=1,maxCollections=1,minExecutions=1})
db=persist.open(nil,{tuner=limited})
local a,b=db:create("a"),db:create("b")
db:transaction(function()
    a:insert({id=1,x=1})
    b:insert({id=1,x=1})
end)
a:where("x",1):count()
b:where("x",1):count()
snap=limited:snapshot()
assert(#snap.queries==1 and snap.droppedQueries==1 and snap.unattributedRows==1)
assert(snap.transactions.committed==1)
snap.queries[1].equality[1]="changed"
assert(limited:snapshot().queries[1].equality[1]=="x")
local begin=db.env.begin
db.env.begin=function(env,write)
    local tx=begin(env,write)
    if write then tx.commit=function() error("PERSIST.OUTCOME_UNKNOWN") end end
    return tx
end
assert(not pcall(a.insert,a,{id=2,x=2}))
assert(limited:snapshot().transactions.unknown==1)
snap=limited:snapshot()
assert((snap.writes.a or 0)+(snap.writes.b or 0)==1)
assert(a:get(2)==nil)
db:close()
limited:reset()
snap=limited:snapshot()
assert(#snap.queries==0 and not next(snap.writes) and snap.droppedQueries==0)
assert(not pcall(persist.open,nil,{tuner=limited,security="secret"}))
local advisor=tuner.new()
db=persist.open(nil,{tuner=advisor,layout="binary"})
local mailbox=db:create("mailbox",{slot=1,indexes={"archived","folder"},
    fields={{"archived","boolean"},{"folder","integer"},{"note","bytes","optional"}}})
db:transaction(function()
    for id=1,40 do mailbox:insert({id=id,archived=false,folder=id%10}) end
end)
local original=mailbox:where("archived",false):where("folder",1):select("id"):take(2):requireIndex()
local advice=tuner.queryAdvice(original)
assert(#advisor:snapshot().queries==0 and advice.current.plan.index=="archived")
assert(advice.current.query==original and advice.current.filterOrder[1]=="archived")
local alternative=assert(advice.alternatives[1])
assert(#advice.alternatives==1 and alternative.plan.index=="folder"
    and alternative.filterOrder[1]=="folder" and alternative.status=="needs replay")
assert(original:explain().index=="archived")
assert(table.concat(original:toTable(),",")=="1,11")
assert(table.concat(alternative.query:toTable(),",")=="1,11")
assert(table.concat(advice.newIndex.definition.fields,",")=="archived,folder"
    and advice.newIndex.status=="needs replay")
local visits={}
for _,q in ipairs(advisor:snapshot().queries) do visits[q.index]=q.visited end
assert(visits.archived==11 and visits.folder==2)
local point=tuner.queryAdvice(mailbox:where("folder",1):where("id",1))
assert(point.current.plan.index=="id" and #point.alternatives==0 and not point.newIndex)
assert(not tuner.queryAdvice(mailbox:where("folder",1):where("note","test")).newIndex)
for _,unsupported in ipairs({
    original:orderBy("folder"),original:where("folder",2),
    original:where(function() error("must not execute") end),
    original:select(function() error("must not execute") end),
}) do
    local ok,err=pcall(tuner.queryAdvice,unsupported)
    assert(not ok and tostring(err):match("PERSIST%.TUNER_QUERY"))
end
db:close()
db=persist.open(nil,{layout="binary"})
mailbox=db:create("mailbox",{slot=1,indexes={"folder"},
    fields={{"folder","integer"},{"note","bytes","optional"}}})
assert(not tuner.queryAdvice(mailbox:where("folder",1):where("note","test")).newIndex)
db:close()
print("PASS query advisor plan alternatives and result parity")
print("PASS bounded workload tuner",provider)
