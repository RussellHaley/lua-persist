local persist=require("persist")
local index=require("persist.index")
local provider,path,layout,key=table.unpack(arg)
local options={provider=provider,layout=layout}
if key then options.compression,options.encryption="lz4",{keyFile=key} end
local request={collection="items",name="rank"}
local identifier={collection="items",name="rank",storeId="original-generation"}
local budget={rows=1}

local function stale(db,target,token)
    local ok,err=pcall(index.check,db,target,budget,token)
    assert(not ok and tostring(err):find("PERSIST.INDEX_CHECK_STALE",1,true),tostring(err))
end

local function start(store)
    local db=persist.open(store,options)
    local schema={indexes={"rank"}}
    if layout=="binary" then schema.slot,schema.fields=1,{{"rank","integer"}} end
    local c=db:create("items",schema)
    for i=1,3 do c:insert({id=i,rank=i}) end
    return db,c
end

local function finish(db,target,token)
    local report
    repeat report,token=index.check(db,target,budget,token) until report.done
    return report
end

local original=start(path)
local _,localToken=index.check(original,request,budget)
local _,durableToken=index.check(original,identifier,budget)
assert(finish(original,request,localToken).ok)
stale(original,identifier,localToken)
stale(original,request,durableToken)
local revision=original.revision
original:close()

local other,c=start(path.."-other")
assert(other.revision==revision)
local pk=c.prefix..c.key(1)
local k=c:_buildIndexEntry("rank",nil,c:_secondary("rank"),c:get(1),pk)
local t=other.env:begin(true)
t:put(k,"incorrect value")
t:commit()
local _,otherToken=index.check(other,request,budget)
assert(otherToken and otherToken~=localToken)
stale(other,request,localToken)
stale(other,{collection="items",name="rank",storeId="other-generation"},durableToken)
local report=finish(other,request,otherToken)
assert(not report.ok and report.wrongValue==1)
other:close()

original=persist.open(path,options)
index.check(original,request,budget)
stale(original,request,localToken)
assert(finish(original,identifier,durableToken).ok)
original:close()
print("PASS index check owner",provider,layout)
