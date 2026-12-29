local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local persist=require("persist")
local index=require("persist.index")
local path,key,mode,phase=table.unpack(arg)
local options={provider="tree",layout="binary"}
if key~="-" then
    options.compression="lz4"
    options.encryption={keyFile=key}
end
local schema={slot=1,indexes={"rank",
    {name="rankGroup",fields={"rank","group"},compact=true}},
    fields={{"rank","integer"},{"group","integer"},{"label","bytes"}},
    cover={rank={"label"}}}
local alternating=mode=="alternating"
local useWorkspace=mode=="workspace" or alternating
local budget={rows=7,bytes=4096}
local n=49

local function fails(code,fn,...)
    local ok,err=pcall(fn,...)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
local function source() return persist.open(path,options) end
local function scratch() return persist.open(path.."-scratch",options) end
local function workspace()
    if alternating then return scratch end
    return scratch()
end
local function closeWorkspace(ws)
    if type(ws)=="table" then ws:close() end
end

local function prepare(db)
    local c=db:create("items",schema)
    for i=1,n do c:insert({id=i,rank=i%7,group=i%3,label="row\0"..i}) end
    return c
end
local function keep(c,remaining)
    assert(c:where("rank",1):select("label"):first()==("row\0".."1"))
    assert(c:where("rank",1):where("group",1):requireIndex():count()==(remaining or 3))
end

local function finish(db,state,opts)
    local steps=0
    while not state.done do
        state=index.step(db,budget,opts)
        assert(not state.paused,state.reason)
        assert(state.rows<=budget.rows and state.bytes<=budget.bytes)
        steps=steps+1
        assert(steps<100)
    end
    assert(not index.status(db))
    return state
end

local db=source()
local ws=useWorkspace and not phase and workspace() or nil
if phase=="prepare" or phase=="prepare-workspace" then
    local c=prepare(db)
    keep(c)
    ws=useWorkspace and workspace() or nil
    local s=index.start(db,{operation="add",collection="items",name="group",
        definition={field="group"},workspace=ws})
    if phase=="prepare" then
        repeat s=index.step(db,{rows=n},{workspace=ws}) until s.phase=="verify"
        s=index.step(db,{rows=n},{workspace=ws})
        assert(s.phase=="verify" and s.verified==n)
    end
    db:close()
    closeWorkspace(ws)
    return
elseif phase=="cutover" then
    index.step(db,budget,{workspace=useWorkspace and workspace() or nil})
    error("fault hook did not terminate")
elseif phase then
    local state=index.status(db)
    ws=useWorkspace and workspace() or nil
    if state then
        assert(state.published==(phase=="root"))
        if phase=="workspace-replay" then assert(state.phase=="build" and state.built==0) end
        finish(db,state,{workspace=ws})
    else
        assert(phase=="root" and not useWorkspace)
    end
    local c=db:collection("items")
    keep(c)
    assert(c:where("group",1):requireIndex():count()==17)
    db:close()
    closeWorkspace(ws)
    print("PASS index package cutover interruption",mode,phase)
    return
end

local c=prepare(db)
local errors,events=0,0
local oldPrefix=c:_secondary("rank")
local compoundPrefix=c.compounds[1].prefix
local request={operation="add",collection="items",name="group",workspace=ws,
    definition={field="group",cover={"label"}},mode="sorted",
    onProgress=function(e)
        assert(e.id and e.operation=="add")
        assert(index.status(db) or e.done)
        events=events+1
    end,
    onError=function(e)
        assert(e.code=="INDEX_LIMIT")
        errors=errors+1
    end}
request.maxGrowthBytes=0
local initialRevision=db.revision
fails("INDEX_LIMIT",index.start,db,request)
assert(errors==1 and events==0 and index.status(db)==nil and db.revision==initialRevision)
request.maxGrowthBytes=1024*1024
local state=index.start(db,request)
assert(events==1 and state.built==0)
fails("INDEX_MAINTENANCE",c.insert,c,{id=900,rank=1,group=1,label="write"})
state=index.step(db,budget,{maxGrowthBytes=0})
assert(state.paused and state.location=="database" and state.built==0 and events==2)
assert(not c.indexes.group)
if ws then
    state=index.step(db,budget,{workspaceMaxGrowthBytes=1})
    assert(state.paused and state.location=="workspace" and state.built==0)
end
local deliveredError
local callbackOk,callbackError=pcall(index.step,db,budget,{
    onProgress=function() error("fixture callback interrupted delivery") end,
    onError=function(e) deliveredError=e end,
})
assert(not callbackOk and tostring(callbackError):find("interrupted delivery",1,true))
assert(deliveredError and deliveredError.code=="JOB_CALLBACK"
    and deliveredError.certainty=="committed" and deliveredError.resumable)
assert(index.status(db).built==budget.rows and not c.indexes.group)
db:close()
closeWorkspace(ws)
db=source()
c=db:collection("items")
assert(index.status(db).built==budget.rows)
if useWorkspace then
    state=index.step(db,budget)
    assert(state.paused and state.location=="workspace")
    ws=workspace()
    if not alternating then fails("INDEX_MAINTENANCE",ws.create,ws,"bad",schema) end
end
state=finish(db,index.status(db),{workspace=ws})
assert(state.verified==n and state.published)
assert(c:_secondary("rank")==oldPrefix and c.compounds[1].prefix==compoundPrefix)
keep(c)
assert(c:where("group",1):requireIndex():count()==17)
assert(c:where("group",1):select("label"):first()==("row\0".."1"))
if ws and not alternating then assert(not ws.indexRebuilding) end

state=index.start(db,{operation="change",collection="items",name="group",
    definition={fields={"group","rank"},compact=true},workspace=ws})
state=index.step(db,budget)
assert(c.indexes.group)
index.cancel(db)
state=finish(db,index.status(db),{workspace=ws})
assert(state.cancelled and not state.published and c.indexes.group)
keep(c)

state=index.start(db,{operation="change",collection="items",name="group",
    definition={fields={"group","rank"},compact=true},workspace=ws})
state=finish(db,state,{workspace=ws})
assert(state.published and not c.indexes.group)
local after=c:where("group",1):where("rank",1):requireIndex()
assert(after:count()==3)
c:update(1,{group=2})
assert(after:count()==2)
keep(c,2)
state=index.start(db,{operation="rebuild",collection="items",name="group",workspace=ws})
finish(db,state,{workspace=ws})
assert(after:count()==2)

state=index.start(db,{operation="drop",collection="items",name="group",workspace=ws})
state=index.step(db,budget)
assert(state.published and state.phase=="cleanup")
assert(not c.indexes.group and #c.compounds==1)
db:close()
db=source()
c=db:collection("items")
finish(db,index.status(db))
assert(c:count()==n)
keep(c,2)
db:close()
closeWorkspace(ws)
print("PASS offline index add, change, drop and rebuild",mode)
