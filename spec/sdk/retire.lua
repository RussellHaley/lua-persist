local persist=require("persist")
local guard={epoch="unlocked",authorizations=0}
function guard:authority() return self.epoch end
function guard:authorize()
    self.authorizations=self.authorizations+1
    return true
end
function guard:valid(token,phase)
    if phase=="delivery" and self.delivery then self.delivery() end
    return token==1
end

local schema={slot=1,fields={{"value","bytes"}}}
local function item(db) return db:collection("items") end
local function provision(path,options)
    local db=persist.open(path,options)
    db:create("items",schema)
    if db:capabilities().syncAndClose then assert(db:syncAndClose()) else db:close() end
end
local function initializedMemory()
    local env=require("persist.providers.memory").open()
    local init=persist.open(nil,{provider={open=function() return env end},layout="binary"})
    init:create("items",schema)
    -- The test owner will take over this synthetic memory environment.
    return env
end
local function seed(owner)
    assert(owner:request(1,function(db)
        assert(db.retire==nil)
        item(db):insert({id=1,value="private"})
    end))
end
local function denied(owner)
    local ok,err=owner:request(1,function() error("retired request was admitted") end)
    assert(not ok and err.code=="DENIED")
end

local function portable()
    local closes=0
    local onClose
    local provider={open=function()
        local env=initializedMemory()
        local close=env.close
        function env:close()
            if onClose then onClose() end
            close(self)
            closes=closes+1
        end
        return env
    end}
    local owner=persist.open(nil,{provider=provider,layout="binary",policy=guard})
    seed(owner)
    assert(owner:request(1,function(db) assert(item(db):get(1).value=="private") end))

    -- A trusted lock event runs while idle, without presenting a client token.
    local before=guard.authorizations
    guard.epoch="locked"
    onClose=function()
        denied(owner)
        local ok,status=owner:retire()
        assert(not ok and not status.closed and status.code=="BUSY")
    end
    local ok,status=owner:retire()
    onClose=nil
    assert(ok and status.closed and not status.checked and closes==1)
    assert(guard.authorizations==before)
    denied(owner)
    ok,status=owner:retire()
    assert(ok and status.closed and closes==1)

    guard.epoch="unlocked"
    owner=persist.open(nil,{provider=provider,layout="binary",policy=guard})
    seed(owner)
    local requestOK,err=owner:request(1,function(db)
        local value=item(db):get(1)
        local retired,pending=owner:retire()
        assert(not retired and not pending.closed and pending.code=="BUSY")
        denied(owner)
        assert(closes==1)
        return value
    end)
    assert(not requestOK and err.code=="DENIED" and closes==2)
    denied(owner)
    assert(owner:retire())

    owner=persist.open(nil,{provider=provider,layout="binary",policy=guard})
    seed(owner)
    guard.delivery=function()
        guard.delivery=nil
        local ok,pending=owner:retire()
        assert(not ok and not pending.closed and pending.code=="BUSY")
    end
    requestOK,err=owner:request(1,function(db)
        item(db):update(1,{value="committed before retirement"})
    end)
    assert(not requestOK and err.code=="DENIED" and err.certainty=="committed" and err.reconcile)
    local retired,retirement=owner:retire()
    assert(not retired and retirement.closed and retirement.reconcile)
    local retryOK,retry=owner:retire()
    assert(not retryOK and retry.closed and retry.reconcile
        and retry.checked==retirement.checked and retry.flags==retirement.flags)
    assert(closes==3)
    denied(owner)

    owner=persist.open(nil,{provider=provider,layout="binary",policy=guard})
    onClose=function()
        local retired,pending=owner:retire()
        assert(not retired and not pending.closed and pending.code=="BUSY")
        denied(owner)
    end
    assert(select("#",owner:close())==0)
    onClose=nil
    ok,status=owner:retire()
    assert(ok and status.closed and not status.checked and closes==4)
    denied(owner)

    local uncertain={open=function()
        local env=initializedMemory()
        local begin=env.begin
        function env:begin(write)
            local tx=begin(self,write)
            local commit=tx.commit
            function tx:commit()
                commit(self)
                error("PERSIST.COMMIT")
            end
            return tx
        end
        return env
    end}
    owner=persist.open(nil,{provider=uncertain,layout="binary",policy=guard})
    requestOK,err=owner:request(1,function(db)
        item(db):insert({id=2,value="uncertain"})
    end)
    assert(not requestOK and err.certainty=="unknown" and err.reconcile)
    assert(select("#",owner:close())==0)
    ok,status=owner:retire()
    assert(not ok and status.closed and status.reconcile)
    retryOK,retry=owner:retire()
    assert(not retryOK and retry.closed and retry.reconcile)
    denied(owner)
end

local function pooled(path,key)
    local native=require("lp_native")
    assert(native.internalCacheLimit==32)
    local options={provider="tree",layout="binary",compression="lz4",encryption={keyFile=key}}
    local secured={provider=options.provider,layout=options.layout,compression=options.compression,
                   encryption=options.encryption,policy=guard}
    provision(path,options)
    local owner=persist.open(path,secured)
    seed(owner)
    local served,value=owner:request(1,function(db) return item(db):get(1) end)
    assert(served and value.value=="private")
    local opened,err=persist.tryOpen(path,options)
    assert(not opened and err.code=="ALLOCATION")
    local before=guard.authorizations
    guard.epoch="locked"
    local ok,status=owner:retire()
    assert(ok and status.closed and status.checked and status.flags==0)
    assert(guard.authorizations==before)
    -- Reclaiming the sole pool without collecting the old owner confirms
    -- the host event released it before any follow-up client request.
    local replacement=persist.open(path,options)
    assert(item(replacement):get(1).value=="private")
    assert(replacement:syncAndClose())
    denied(owner)
    assert(value.value=="private")
end

portable()
if arg[2]=="lab" then
    -- The platform fixture can revoke the opaque key and inspect only its
    -- own instrumented static pool.
    local lab,native=require("lab"),require("lp_native")
    local options={provider="tree",layout="binary",compression="lz4",
        encryption={keyRef=lab.issue(1)}}
    provision(assert(arg[1]),options)
    options.policy=guard
    local owner=persist.open(arg[1],options)
    local marker="unique-TEST-1234"
    assert(owner:request(1,function(db)
        item(db):insert({id=1,value=marker..("x"):rep(512)})
        assert(item(db):get(1).value:sub(1,#marker)==marker)
    end))
    assert(native.marker(0)+native.marker(1)>0)
    lab.revoke(1)
    guard.epoch="locked"
    local ok,status=owner:retire()
    assert(not ok and status.closed and not status.checked)
    assert(native.empty() and native.marker(0)+native.marker(1)==0)
    denied(owner)

    guard.epoch="unlocked"
    local device=lab.device(2)
    options.encryption={keyRef=lab.issue(2)}
    options.policy=nil
    provision(device,options)
    options.policy=guard
    owner=persist.open(device,options)
    seed(owner)
    lab.inject(1)
    ok,status=owner:retire()
    assert(not ok and status.closed and status.checked and status.flags==1)
    assert(native.empty())
    denied(owner)
elseif arg[1] then
    pooled(arg[1],assert(arg[2]))
end
print("PASS trusted idle and reentrant owner retirement")
