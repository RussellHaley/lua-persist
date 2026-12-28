-- Only examines the instrumented single-owner fixture with synthetic data.
local p,lab,native=require("persist"),require("lab"),require("lp_native")
local guard={live=true}
function guard:authority() return "fixture" end
function guard:authorize() return true end
function guard:valid(token) return token==1 and self.live end
local opts={provider="tree",layout="binary",compression="lz4",encryption={keyRef=lab.issue(1)}}
local catalog=p.open(arg[1],opts)
local schema={slot=1,fields={{"body","bytes"}}}
local creating=catalog.create~=nil
if creating then catalog:create("rows",schema) end
assert(catalog:syncAndClose())
opts.policy=guard
local owner=p.open(arg[1],opts)
local function request(fn)
    return owner:request(1,function(d)
        local c
        if creating then c=d:collection("rows") else c=d:collection("rows",schema) end
        return fn(c,d)
    end)
end
local marker="unique-TEST-1234"
assert(request(function(c) c:insert({id=1,body=marker..("S"):rep(512)}) end))
local function fetch(c) return c:get(1) end
local ok,row=request(fetch)
assert(ok and row.body:sub(1,16)==marker)
local function checkpoint(stage)
    local n=native.marker(0)+native.marker(1)
    print(stage,n,row.body:sub(1,16)==marker)
    return n
end
assert(checkpoint("request complete")>0)
guard.live=false
local allowed,err=request(fetch)
assert(not allowed and err.code=="DENIED")
checkpoint("policy denied")
lab.revoke(1)
checkpoint("key revoked, idle")
guard.live=true
allowed,err=request(fetch)
assert(not allowed and err.code=="DENIED")
assert(checkpoint("native key check")==0)
owner:close()
collectgarbage("collect")
assert(native.empty() and checkpoint("closed and collected")==0 and row.body:sub(1,16)==marker)
print("PASS denied requests and purge, held Lua result survives")
