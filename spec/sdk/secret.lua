local persist=require("persist")

local function fixture()
    -- Keep an inert test handle and check identity. Production providers own and
    -- validate their own opaque handles independently of this facade.
    local state={epoch="generation-1",handle=io.stdin,calls=0,releases=0}
    local guard={
        authority=function() return state.epoch end,
        valid=function(_,token,phase)
            if phase=="delivery" then
                if state.expire then return false end
                if state.switchOnDelivery then state.epoch="generation-2" end
            end
            return token=="grant"
        end,
        authorize=function(_,request,token)
            return request.handle==state.handle and token=="grant" and not state.refuse
        end,
    }
    local provider={
        qualified=function() return not state.unqualified end,
        validate=function(_,handle,operation)
            return handle==state.handle and (operation=="verify" or operation=="otp")
        end,
        invoke=function(_,operation)
            state.calls=state.calls+1
            if state.invoke then return state.invoke() end
            if operation=="verify" then return false end
            return 1729
        end,
        retire=function()
            state.releases=state.releases+1
            if state.releaseError then error("synthetic private marker") end
            return true
        end,
    }
    return state,{security="secret",policy=guard,secretProvider=provider,secretOperations={
        verify={result="boolean"},otp={result="decimal",digits=6}
    }}
end

local function rejected(owner,code,token,name,handle,...)
    local ok,reason=owner:request(token,name,handle,...)
    assert(not ok and reason.code==code and reason.certainty=="none")
    assert(reason.message==nil and reason.value==nil and reason.stats==false)
end

local s,opts=fixture()
local owner=persist.open(nil,opts)
local cap=owner:capabilities()
assert(cap.securityProfile=="secret" and not cap.recordAccess and cap.providerOperations)
assert(type(cap.securityWarning)=="string")
assert(not owner.collection and not owner.transaction and not owner.get)
local bulkMethods={"insertMany","updateMany","stream","newJob","pending","jobStatus","abandon"}
for _,method in ipairs(bulkMethods) do
    assert(owner[method]==nil,method.." exposed on Secret owner")
    rejected(owner,"DENIED","grant",method,s.handle)
end
local callbackRan=false
local function bulkCallback()
    callbackRan=true
end
rejected(owner,"DENIED","grant",bulkCallback,s.handle)
rejected(owner,"DENIED","grant","verify",s.handle,bulkCallback)
assert(not callbackRan and s.calls==0)
opts.secretOperations.otp.digits=8
opts.secretProvider.invoke=function() error("must use captured method") end
local ok,value=owner:request("grant","otp",s.handle)
assert(ok and value=="001729")
ok,value=owner:request("grant","verify",s.handle)
assert(ok and value==false)
rejected(owner,"DENIED","grant","get",s.handle)
rejected(owner,"DENIED","grant","verify",io.stderr)
rejected(owner,"DENIED","grant","verify","foreign")
rejected(owner,"DENIED","wrong","verify",s.handle)
rejected(owner,"DENIED","grant","verify",s.handle,function() error("not passed") end)
assert(s.calls==2)
s.refuse=true
rejected(owner,"DENIED","grant","verify",s.handle)
s.refuse=false
s.invoke=function() return "001729" end
rejected(owner,"INTEGRITY","grant","otp",s.handle)
s.invoke=function() return 1000000 end
rejected(owner,"INTEGRITY","grant","otp",s.handle)
s.invoke=function() error("synthetic private marker") end
rejected(owner,"IO","grant","otp",s.handle)
s.invoke=function() coroutine.yield("synthetic private marker") end
rejected(owner,"IO","grant","otp",s.handle)
s.invoke=nil
s.expire=true
rejected(owner,"DENIED","grant","otp",s.handle)
assert(s.releases==0)
s.expire=false
assert(owner:request("grant","otp",s.handle))
s.epoch="generation-2"
rejected(owner,"DENIED","grant","otp",s.handle)
assert(s.releases==1)
local retired,status=owner:retire()
assert(retired and status.closed and not status.checked and s.releases==1)

s,opts=fixture()
owner=persist.open(nil,opts)
s.switchOnDelivery=true
rejected(owner,"DENIED","grant","otp",s.handle)
assert(s.calls==1 and s.releases==1)

s,opts=fixture()
owner=persist.open(nil,opts)
s.invoke=function()
    rejected(owner,"BUSY","grant","otp",s.handle)
    local success,pending=owner:retire()
    assert(not success and not pending.closed and pending.code=="BUSY")
    return 1
end
rejected(owner,"DENIED","grant","otp",s.handle)
assert(s.releases==1)
assert(owner:retire())
assert(s.releases==1)

s,opts=fixture()
owner=persist.open(nil,opts)
s.releaseError=true
retired,status=owner:retire()
assert(not retired and not status.closed and status.code=="IO" and status.message==nil)
rejected(owner,"DENIED","grant","otp",s.handle)
assert(s.calls==0 and s.releases==1)
s.releaseError=false
retired,status=owner:retire()
assert(retired and status.closed and s.releases==2)
assert(owner:retire())
assert(s.releases==2)

s,opts=fixture()
s.unqualified=true
local admitted,err=pcall(persist.open,nil,opts)
assert(not admitted and err:match("PERSIST.SECURITY_UNAVAILABLE$"))
s.unqualified=false
admitted,err=pcall(persist.open,"secret.db",opts)
assert(not admitted and err:match("PERSIST.SECURITY_PROFILE$"))
opts.secretOperations.otp={result="bytes"}
admitted,err=pcall(persist.open,nil,opts)
assert(not admitted and err:match("PERSIST.SECURITY_PROFILE$"))
assert(s.calls==0 and s.releases==0)
print("PASS Secret typed provider operations, revocation and idle retirement")
