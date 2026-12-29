local persist=require("persist")
local index=require("persist.index")
local path,key=table.unpack(arg)
local options={provider="tree",layout="binary"}
if key then options.compression,options.encryption="lz4",{keyFile=key} end
local db=persist.open(path,options)
local c=db:create("items",{slot=1,fields={{"rank","integer"}},indexes={"rank"}})
c:insert({id=1,rank=1})

local failure
local job=index.start(db,{operation="rebuild",collection="items",name="rank",
    onProgress=function(event)
        if event.done then
            event.id="changed by callback"
            error("delivery failed")
        end
    end,
    onError=function(event) failure=event end})
local ok,err
repeat
    ok,err=pcall(index.step,db,{rows=1})
until not ok or err.done
assert(not ok and tostring(err):find("delivery failed",1,true))
assert(failure.id==job.id and failure.completed==1 and failure.phase=="done")
assert(failure.done and failure.published and failure.certainty=="committed"
    and failure.code=="JOB_CALLBACK" and not failure.resumable)
assert(not index.status(db))
db:close()
db=persist.open(path,options)
assert(not index.status(db) and db:collection("items"):where("rank",1):count()==1)
db:close()
print("PASS completed index callback failure")
