local p=require("persist")
local version,phase,provider,layout,path,key=table.unpack(arg)
-- Exercise the shared journal, with no 0.4 bulk job or streamed reaction state.
local opts={provider=provider,layout=layout,journal=true}
if key then
    opts.compression="lz4"
    opts.encryption={keyFile=key}
end
local db=p.open(path,opts)
if key then assert(db:space().unitBytes==512) end

local schema={indexes={"group"}}
local auditSchema={}
if layout=="binary" then
    schema.slot=1
    schema.fields={{"group","integer"},{"reading","float"},{"active","boolean"},
        {"body","bytes"},{"note","bytes","optional"}}
    schema.cover={group={"reading"}}
    auditSchema={slot=2,fields={{"changes","integer"}}}
end
local strict=version=="v0.5.0" or version=="v0.6.0"
local function collection(name,definition)
    if strict then
        if phase=="seed" then return db:create(name,definition) end
        return db:collection(name)
    end
    return db:collection(name,definition)
end
local records=collection("records",schema)
local audit=collection("audit",auditSchema)
local originalId,removedId,addedId=-17,"remove\0me","add\0me"
local originalBody=("shared\0store"):rep(40)
local updatedBody=("updated\0store"):rep(40)
local function checkRow(id,group,reading,active,body,note)
    local row=assert(records:get(id))
    assert(row.id==id and row.group==group and row.active==active and row.body==body and row.note==note)
    assert(math.type(row.reading)=="float" and row.reading==reading)
    if reading==0 then assert(1/row.reading==-math.huge) end
    assert(records:where("group",group):first().id==id)
    assert(records:where("group",group):select("reading"):first()==reading)
end

local expected
if phase=="mutate" then expected={[originalId]="insert",[removedId]="insert"}
elseif phase=="verify" then expected={[originalId]="update",[removedId]="delete",[addedId]="insert"} end
db:reaction("audit",{watch=records,writes={"audit"},version=1,run=function(event,tx)
    assert(event.depth==1 and event.chain==event.revision and expected)
    for _,item in ipairs(event.items) do
        assert(expected[item.id]==item.operation)
        expected[item.id]=nil
    end
    assert(next(expected)==nil)
    tx.audit:insert({id=event.revision,changes=#event.items})
end})

local function dispatch(jobs)
    assert(db:resumeReactions()==jobs)
    assert(db:dispatch()==jobs and #db.errors==0 and db:dispatch()==0)
end
local function checkMutated()
    assert(records:count()==2 and not records:get(removedId))
    assert(records:where("group",1):count()==0 and records:where("group",2):count()==0)
    checkRow(originalId,3,-0.0,true,updatedBody,"now present")
    checkRow(addedId,4,4.5,false,"added")
end

if phase=="seed" then
    local initial=db.revision
    db:transaction(function()
        audit:insert({id=0,changes=0})
        audit:delete(0)
        records:insert({id=originalId,group=1,reading=1.25,active=false,body=originalBody})
        records:insert({id=removedId,group=2,reading=-2.5,active=true,body="removed later",note="present"})
    end)
    assert(db.revision==initial+1 and #db.queue==1)
elseif phase=="mutate" then
    local seedRevision=db.revision
    assert(records:count()==2 and audit:count()==0)
    checkRow(originalId,1,1.25,false,originalBody)
    checkRow(removedId,2,-2.5,true,"removed later","present")
    dispatch(1)
    assert(audit:get(seedRevision).changes==2)
    db:transaction(function()
        local patch={group=3,reading=-0.0,active=true,body=updatedBody,note="now present"}
        if version~="v0.3.0rc5" then
            assert(records:updateMany(records:where("group",1),function() return patch end)==1)
        else records:update(originalId,patch) end
        records:delete(removedId)
        records:insert({id=addedId,group=4,reading=4.5,active=false,body="added"})
    end)
    assert(db.revision==seedRevision+2 and #db.queue==1)
elseif phase=="verify" then
    local updateRevision=db.revision
    assert(audit:count()==1 and audit:get(updateRevision-2).changes==2)
    checkMutated()
    dispatch(1)
    assert(audit:get(updateRevision).changes==3)
else
    assert(phase=="confirm" and audit:count()==2)
    assert(audit:get(db.revision-3).changes==2 and audit:get(db.revision-1).changes==3)
    checkMutated()
    dispatch(0)
end
if version~="v0.3.0rc5" then assert(#db:pending()==0) end
db:close()
