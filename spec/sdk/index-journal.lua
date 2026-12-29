local persist=require("persist")
local index=require("persist.index")
local codec=require("persist.codec")
local provider,path,layout,key=table.unpack(arg)
local options={provider=provider,layout=layout,journal=true,compactJournal=true}
local itemsSchema={indexes={"rank"}}
local summarySchema={}
if layout=="binary" then
    itemsSchema.slot,itemsSchema.fields=1,{{"rank","integer"}}
    summarySchema.slot,summarySchema.fields=2,{{"count","integer"}}
end
if key then options.compression,options.encryption="lz4",{keyFile=key} end
local target={collection="items",name="rank"}
local job={operation="rebuild",collection="items",name="rank"}

local function fails(code,fn,...)
    local ok,err=pcall(fn,...)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end

local function register(db,version)
    local c=db:collection("items")
    db:collection("summary")
    db:reaction("summary",{watch=c,writes={"summary"},version=version,run=function(event,scope)
        assert(#event.items==1)
        local id=event.items[1].id
        scope.summary:insert({id=id,count=scope.items:count()})
    end})
    return c
end

local db=persist.open(path,options)
db:create("items",itemsSchema)
db:create("summary",summarySchema)
local c=register(db,1)
c:insert({id=1,rank=1})
local root=db.revision
local manifest=db:_read(function(t) return assert(t:get("J")) end)
fails("BUSY",index.check,db,target)
fails("BUSY",index.start,db,job)
db:close()

local ordinary={provider=provider,layout=layout,compression=options.compression,encryption=options.encryption}
fails("JOURNAL_REQUIRED",persist.open,path,ordinary)
db=persist.open(path,options)
register(db,1)
fails("BUSY",index.check,db,target)
assert(db:resumeReactions()==1 and db:dispatch()==1)
assert(db:collection("summary"):get(1).count==1)
local report,checkpoint
repeat report,checkpoint=index.check(db,target,{rows=1},checkpoint) until report.done
assert(report.ok and report.primaryRows==1)
local s=index.start(db,job)
assert(not s.done and s.phase=="build")
fails("INDEX_MAINTENANCE",db:collection("items").insert,db:collection("items"),{id=2,rank=2})
db:close()

fails("JOURNAL_REQUIRED",persist.open,path,ordinary)
db=persist.open(path,options)
register(db,2)
fails("RULE_MISMATCH",db.resumeReactions,db)
fails("BUSY",index.status,db)
db:close()

db=persist.open(path,options)
c=register(db,1)
assert(db:resumeReactions()==0 and index.status(db).phase=="build")
fails("INDEX_MAINTENANCE",db.dispatch,db)
repeat s=index.step(db,{rows=1}) until s.done
assert(s.published and s.built==1 and s.verified==1)
db:_read(function(t)
    assert(t:get("J")==manifest and not t:get("C"..codec.key(root)))
    assert(t:cursor("Q",false)()==nil)
end)
c:insert({id=2,rank=2})
assert(db:dispatch()==1 and db:collection("summary"):get(2).count==2)
db:close()
print("PASS index journal",provider,layout)
