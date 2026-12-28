local p,lab=require("persist"),require("lab")
local guard={}
function guard:authority() return "generation" end
function guard:authorize(_) return true end
function guard:valid(token,phase) return token==1 and phase~=self.stop end
local function failure(label,code,phase,certainty,ok,r)
    assert(not ok and r and not r.stats and not r.secret,label)
    print(label,r.category,r.code,r.cause,r.phase,r.certainty,tostring(r.reconcile))
    assert(r.code==code and r.phase==phase and r.certainty==certainty,label)
    assert(r.reconcile==(certainty=="committed" or certainty=="unknown"))
end
local dev=lab.device()
local opts={provider="tree",compression="lz4",encryption={keyRef=lab.issue(1)}}
local probe=p.open()
local strict=probe.create~=nil
probe:close()
local schema={indexes={"stamp"}}
local function provision(path,options)
    if not strict then return end
    local init=p.open(path,options)
    init:create("items",schema)
    if init:capabilities().syncAndClose then assert(init:syncAndClose()) else init:close() end
end
provision(dev,opts)
opts.policy=guard
local owner=p.open(dev,opts)
local function request(fn)
    return owner:request(1,function(db)
        local c
        if strict then c=db:collection("items") else c=db:collection("items",schema) end
        return fn(c,db)
    end)
end
local function add(id)
    return function(c) c:insert({id=id,stamp=id}) return {secret=id} end
end
guard.stop="commit"
failure("revoked-before","DENIED","prepare","aborted",request(add(1)))
guard.stop="delivery"
failure("revoked-after","DENIED","delivery","committed",request(add(2)))
guard.stop=nil
failure("two-writers","BUSY","delivery","committed",request(function(c,db)
    db:transaction(function() add(3)(c) end)
    db:transaction(function() add(4)(c) end)
end))
lab.inject(2)
failure("second-flush","IO","commit","unknown",request(add(5)))
owner:close()
lab.inject(0)
owner=p.open(dev,opts)
local ok,e=request(function(c)
    assert(not c:get(1) and c:get(2) and c:get(3) and not c:get(4) and c:get(5))
end)
assert(ok,e and e.phase)
owner:close()
local cursor={open=function()
    local e=require("persist.providers.memory").open()
    local begin=e.begin
    function e:begin(w) local t=begin(self,w) t.seek=nil return t end
    return e
end}
for _,provider in ipairs({"tree",require("persist.providers.memory"),cursor}) do
    local native=provider=="tree"
    local config
    if native then
        config={provider=opts.provider,compression=opts.compression,encryption=opts.encryption}
        provision(arg[1],config)
    elseif strict then
        local env=provider.open()
        config={provider={open=function() return env end}}
        local init=p.open(nil,config)
        init:create("items",schema)
        -- The test request owner takes over the same memory environment.
    else config={provider=provider} end
    config.policy=guard
    owner=p.open(native and arg[1] or nil,config)
    assert(request(function(c)
        c:insertMany(10,function(i,r) r.id=i r.stamp=i end)
    end))
    local function pages(c)
        local q=c:orderBy("stamp"):requireIndex():select({"id"}):requireBounded(4):withStats()
        local a=q:page(3)
        assert(a.stats.visited==4 and a.stats.returned==3 and a.stats.primaryFetches==4 and a.next)
        local b=q:after(a.next):page(3)
        assert(b.rows[1].id==4 and b.stats.visited==4 and b.stats.decodedBytes>0)
        return b.next
    end
    if provider~=cursor then
        local success,token=request(pages)
        assert(success and token)
        local hit,denied=request(function(c)
            return c:orderBy("stamp"):requireIndex():select({"id"}):requireBounded(4):after(token):page(3)
        end)
        assert(not hit and denied.code=="TOKEN")
        local done,f=request(function(c)
            return c:orderBy("stamp"):requireBounded(3):withStats():page(3)
        end)
        assert(not done and f.code=="BUDGET" and f.stats.visited==3)
    else
        failure("cursor-page","PLAN","read","none",request(pages))
    end
    assert(request(function(c)
        local rows,s=c:where("stamp",3):requireIndex():requireBounded(1):select({"id"}):withStats():take(1):toTable()
        assert(rows[1].id==3 and s.visited==1 and s.primaryFetches==1)
    end))
    owner:close()
    print("PASS",native and "encrypted" or provider==cursor and "cursor" or "custom-seek")
end
