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
    if r.collection=="messages" then
        assert(r.committedRows==131 and r.writeCountsComplete)
        if r.definition.fields then compound=r else scalar=r end
    end
end
assert(scalar.definition.field=="peer" and scalar.executions==3)
assert(table.concat(compound.definition.fields,",")=="peer,stamp" and compound.executions==6)
assert(scalar.visited==393 and compound.discarded>0)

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
    db=persist.open(path,options)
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
print("PASS bounded workload tuner",provider)
