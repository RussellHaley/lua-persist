-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=dofile("spec/rc3/setup.lua")
local path,limit=arg[1],tonumber(arg[2])
local persist=require("persist")
local wrapper=testProtected
local raw=require("persist.providers.lmdb")
local old=raw.open
for _,cap in ipairs({0,65537,4096,-1,1.25,"1048576"}) do
    local ok,err=persist.tryOpen(path,{provider="lmdb",mapBytes=cap})
    assert(not ok and err.category=="capacity")
end
local env
-- Preserve cause independently of the service's conservative commit code.
local failure=require("persist.failure")
local describe=failure.describe
local observed
failure.describe=function(...)
    local info=describe(...)
    if info.cause=="capacity" then observed=info end
    return info
end
raw.open=function(file,opts)
    opts.mapBytes=limit
    env=old(file,opts)
    return env
end
local grants={["contacts.edit"]=true,["contacts.read"]=true,session=true,
    ["messages.read"]=true,["loop.view"]=true}
local function access(permission) return grants[permission]==true end
local function start(fresh)
    local service=assert(loadfile(root.."handset.lua"))(path,"lmdb",true,nil,fresh,limit,nil,access,records)
    assert(env:capacity().mapBytes==limit)
    return service,service.store
end
local function verify(last)
    -- Verify the synthetic fixture offline through its protected adapter.
    local db=persist.open(path,{provider=wrapper,mapBytes=limit})
    declare(db,"legacy_contacts",{indexes={"name"}})
    declare(db,"legacy_inbound_events")
    declare(db,"legacy_messages",{indexes={"conversation_id"}})
    declare(db,"legacy_conversations",{indexes={"peer_number"}})
    declare(db,"legacy_flow_events",{indexes={"source"}})
    local c=db.collections
    for i=3,last do
        assert(c.legacy_contacts:get(i).name=="Test "..i)
        assert(c.legacy_inbound_events:get("synthetic"..i))
        local m=c.legacy_messages:get(i)
        assert(m and m.body=="Sample" and m.conversation_id==i)
        assert(c.legacy_conversations:get(i).peer_number=="777"..tostring(10000+i))
        assert(c.legacy_flow_events:get(m.event).message_id==i)
    end
    db:close()
end
local service,s=start(true)
local first,failed,contacts=3,nil,2
local begin=clock_ns()
local function pair(i)
    local peer="777"..tostring(10000+i)
    if contacts<i then
        assert(service.save(0,"Test "..i,{{number=peer,label=""}},true,"","",""))
        contacts=i
    end
    assert(s.receive_simulated("synthetic"..i,peer,"Sample",100000+i)=="received")
end
for i=first,1000 do
    observed=nil
    local ok,e=pcall(pair,i)
    if not ok then
        assert(observed and observed.code=="CAPACITY",tostring(e))
        assert(e==(observed.reconcile and "DATA.COMMIT_UNKNOWN" or "DATA.STORAGE_FULL"),tostring(e))
        failed=i break
    end
end
local completed=(failed or 1001)-3
local cap=env:capacity()
local elapsed=clock_ns()-begin
service.close()
service,s=start(false)
assert(s.contacts_count("")==contacts and s.conversation_count("")==completed+2)
local _,n=service.flow.list("All","",1)
assert(n==completed+2,n)
service.close()
verify(completed+2)
if failed then
    limit=16777216
    service,s=start(false)
    for i=failed,1000 do pair(i) end
    service.close()
    service,s=start(false)
    assert(s.contacts_count("")==1000 and s.conversation_count("")==1000)
    service.close()
    verify(1000)
    assert(not pcall(old,path,{mapBytes=65536}))
end
assert((cap.mapBytes==1048576)==(failed~=nil))
usage(0,0)
print("PASS",cap.mapBytes,completed,elapsed,cap.highWaterBytes,cap.tailBytes)
