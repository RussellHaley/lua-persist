local p=require("persist")
local probe=p.open()
local strict=probe.create~=nil
probe:close()
local path=arg[1]
local guard={generation="open"}
function guard:authority() return self.generation end
function guard:valid(token,phase)
    return not self.revoked and token==self.token and phase~=self.stop
end
function guard:authorize(r,token)
    assert(token==self.token)
    if r.operation=="maintenance" then return self.admin==true end
    assert(r.schema and r.collection=="items")
    if r.operation=="point" then
        self.points=self.points+1
        if self.untilPoint==self.points then self.revoked=true end
    end
    if r.operation=="before" then self.before=true end
    if r.operation=="write" then
        assert(r.mutation and r.phase and r.fields)
        if r.phase=="actual" and r.mutation=="update" then
            self.changed=table.concat(r.fields)
        end
    end
    return (not self.deny or r.id~=self.deny) and (not self.refuse or r.phase~=self.refuse)
end
local custom={open=function()
    local e=require("persist.providers.memory").open()
    function e:window() error("unchecked acceleration") end
    function e:lookup() error("unchecked lookup") end
    return e
end}
for _,opts in ipairs({{provider="tree",maxBytes=1},{provider="tree",encryption={}},{provider="memory",cachePages=16},{acceleration=true}}) do
    opts.policy=guard
    assert(not p.tryOpen(path,opts))
end
for _,backend in ipairs({"memory",custom,"tree","sqlite","mapped","file","lmdb","large"}) do
for _,layout in ipairs({"binary","classic"}) do
    local opts={provider=backend,policy=guard,layout=layout}
    if backend=="tree" or backend=="large" then
        opts.provider="tree"
        opts.encryption={keyRef=require("lab").issue(1)}
        opts.compression="lz4"
        opts.largeVolume=backend=="large" or nil
    end
    if backend=="lmdb" then opts.mapBytes=4194304 end
    local schema={indexes={"stamp"}}
    if layout=="binary" then
        schema.slot=1
        schema.fields={{"stamp","integer"},{"body","bytes"}}
        schema.cover={stamp={"body"}}
    end
    local filename=path..tostring(backend)..layout
    local catalog
    if strict then
        local plan={}
        for k,v in pairs(opts) do if k~="policy" then plan[k]=v end end
        if backend=="memory" or backend==custom then
            local env=(type(backend)=="table" and backend or require("persist.providers.memory")).open()
            local factory={open=function() return env end}
            plan.provider,opts.provider=factory,factory
            catalog=p.open(nil,plan)
            catalog:create("items",schema)
        else
            catalog=p.open(filename,plan)
            catalog:create("items",schema)
            catalog:close()
        end
    end
    local d=p.open(filename,opts)
    assert(not d.env and not d._read and not d.writer)
    local cap=d:capabilities()
    assert(cap.policy.point and not cap.policy.nativeWindow and cap.projection=="portable")
    local function run(fn,code,certainty)
        guard.points=0
        guard.token={}
        local ok,r=d:request(guard.token,function(db)
            assert(not db.env and not db._read)
            local c
            if strict then c=db:collection("items") else c=db:collection("items",schema) end
            return fn(c,db)
        end)
        if code then
            assert(not ok and r.code==code and not r.stats, tostring(r.code).."/"..r.phase)
            if certainty then assert(r.certainty==certainty and r.reconcile==(certainty=="committed")) end
        else assert(ok,not ok and (tostring(r.code).."/"..r.phase) or nil) end
        return r
    end
    if backend=="tree" or backend=="large" then
        assert(cap.limits.largeVolume and cap.limits.unitBytes==512 and cap.limits.keyBytes==256)
        run(function(c)
            assert(not c.db and not c._row and not c._stage)
            assert(c:preflight({id=7,stamp=7,body="test"}).fits)
            local tooBig=c:preflight({id=7,stamp=7,body=string.rep("x",2000)})
            assert(not tooBig.fits and tooBig.code=="VALUE_LIMIT" and not c:get(7))
        end)
    end
    run(function(c)
        c:insertMany(40,function(i,r) r.id=i r.body="private" r.stamp=i end)
    end)
    for _,id in ipairs({3,99}) do
        guard.deny=id
        run(function(c) return c:getMany({1,id,2},{stats=true}) end,"DENIED")
        run(function(c) return c:where("id",id):first() end,"DENIED")
        run(function(c) return c:getWithRevision(id) end,"DENIED")
        run(function(c) return c:updateIf(id,{body="hidden"},1) end,"DENIED")
        run(function(c) return c:deleteIf(id,1) end,"DENIED")
        run(function(c) return c:insert{id=id,stamp=id,body="hidden"} end,"DENIED")
    end
    guard.deny=3
    run(function(c) return c:orderBy("stamp"):take(4):select("body"):toTable() end,"DENIED")
    run(function(c) return c:where("stamp",3):first() end,"DENIED")
    run(function(c) return c:orderBy("stamp"):withStats():page(5) end,"DENIED")
    run(function(c) return c:count() end,"DENIED")
    guard.deny=nil
    guard.before=false
    guard.refuse="intent"
    run(function(c) c:update(1,{body="bad"}) end,"DENIED","aborted")
    assert(not guard.before)
    guard.refuse="actual"
    run(function(c) c:update(1,{body="bad",stamp=1}) end,"DENIED","aborted")
    assert(guard.before and guard.changed=="body")
    guard.refuse=nil
    run(function(c,db)
        db:transaction(function(tx)
            tx.items:update(1,{body="pending"})
            assert(c:get(1).body=="pending")
            guard.deny=2
            pcall(c.delete,c,2)
        end)
    end,"ABORTED","aborted")
    guard.deny=nil
    guard.stop="commit"
    run(function(c) c:update(1,{body="bad"}) end,"DENIED","aborted")
    guard.stop="delivery"
    run(function(c) c:update(2,{body="saved"}) end,"DENIED","committed")
    guard.stop=nil
    local saved,anchor,events
    run(function(c,db)
        saved=c
        assert(c:get(1).body=="private" and c:get(2).body=="saved")
        local q=c:orderBy("stamp")
        anchor=q:page(2).next
        assert(q:after(anchor):page(2).rows[1].id==3)
        c:subscribe(function() events=true end,{initial=true})
    end)
    assert(not pcall(saved.get,saved,1))
    run(function(c) return c:orderBy("stamp"):after(anchor):page(2) end,"TOKEN")
    run(function(c,db) db:dispatch() end)
    assert(not events)
    guard.stop="observer"
    run(function(c,db)
        c:subscribe(function() events=true end,{initial=true})
        db:dispatch()
    end,"DENIED")
    assert(not events)
    guard.stop=nil
    guard.untilPoint=7
    run(function(c) return c:toTable() end,"DENIED")
    assert(guard.points==7)
    guard.revoked,guard.untilPoint=false,nil
    if cap.maintenance then
        run(function(c,db) db:compactStep(1) end,"DENIED")
        guard.admin=true
        run(function(c,db) db:compactStep(1) end)
        guard.admin=false
    end
    if backend=="tree" then
        run(function(c)
            local buffer=c:get(1)
            require("lab").lock(true)
            return buffer
        end,"DENIED")
        require("lab").lock(false)
    end
    guard.generation="changed"
    run(function() error("entered") end,"DENIED")
    guard.generation="open"
    d:close()
    print("PASS",type(backend)=="string" and backend or "custom",layout)
end
end
