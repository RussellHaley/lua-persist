-- Trusted-provider operations. No database handle or record API crosses this boundary.
local failure=require("persist.failure")
local M={}
local option={security=true,policy=true,secretProvider=true,secretOperations=true}

local function plain(value)
    return type(value)=="table" and not getmetatable(value)
end

local function declared(config)
    assert(plain(config),"PERSIST.SECURITY_PROFILE")
    local operations={}
    local count=0
    for name,definition in pairs(config) do
        count=count+1
        assert(count<=32 and type(name)=="string" and #name<=32
            and name:match("^[a-z][a-z0-9_]*$") and plain(definition),"PERSIST.SECURITY_PROFILE")
        for key in pairs(definition) do
            assert(key=="result" or key=="digits","PERSIST.SECURITY_PROFILE")
        end
        local result,digits=definition.result,definition.digits
        assert((result=="boolean" and digits==nil) or (result=="decimal"
            and math.type(digits)=="integer" and digits>=6 and digits<=8),"PERSIST.SECURITY_PROFILE")
        operations[name]={result=result,digits=digits}
    end
    assert(count>0,"PERSIST.SECURITY_PROFILE")
    return operations
end

local function denied(code,phase)
    return false,failure.describe("PERSIST."..code,{phase=phase,certainty="none"})
end

function M.open(path,opts,atomic)
    assert(path==nil and plain(opts) and opts.security=="secret","PERSIST.SECURITY_PROFILE")
    for name in pairs(opts) do assert(option[name],"PERSIST.SECURITY_PROFILE") end
    local guard,provider=opts.policy,opts.secretProvider
    assert(plain(guard) and plain(provider),"PERSIST.SECURITY_UNAVAILABLE")
    local authority,valid,authorize=guard.authority,guard.valid,guard.authorize
    local qualified,validate,invoke,release=provider.qualified,provider.validate,provider.invoke,provider.retire
    assert(type(authority)=="function" and type(valid)=="function" and type(authorize)=="function"
        and type(qualified)=="function" and type(validate)=="function" and type(invoke)=="function"
        and type(release)=="function","PERSIST.SECURITY_UNAVAILABLE")
    local operations=declared(opts.secretOperations)
    local checked,supported=pcall(atomic,qualified,provider)
    assert(checked and supported==true,"PERSIST.SECURITY_UNAVAILABLE")
    local admitted,epoch=pcall(atomic,authority,guard)
    assert(admitted and type(epoch)=="string" and #epoch>0,"PERSIST.DENIED")

    local busy,retiring,closing,closed=false,false,false,false
    local function status(ok,code)
        return ok,{closed=closed,checked=false,code=code,flags=0,reconcile=false}
    end
    local function retire()
        retiring=true
        if closed then return status(true,false) end
        if busy or closing then return status(false,"BUSY") end
        closing=true
        local ok,result=pcall(atomic,release,provider)
        closing=false
        closed=ok and result==true
        return status(closed,not closed and "IO" or false)
    end
    local function sameEpoch()
        if retiring then return false end
        if authority(guard)~=epoch then retiring=true end
        return not retiring
    end
    local function live(token,phase)
        return sameEpoch() and valid(guard,token,phase)==true and sameEpoch()
    end

    local owner={}
    function owner:capabilities()
        return {version=1,securityProfile="secret",providerOperations=true,recordAccess=false,
            policy={version=1,request=true,revalidation=true,retire=true},
            securityWarning="Provider crossing and authorization can add latency. Measure on the deployment target."}
    end
    function owner:retire() return retire() end
    function owner:request(token,name,handle,...)
        if retiring then return denied("DENIED","begin") end
        if busy then return denied("BUSY","begin") end
        local definition=type(name)=="string" and operations[name]
        local tokenType=type(token)
        if not definition or type(handle)~="userdata" or select("#",...)~=0
            or (tokenType~="string" and tokenType~="userdata" and math.type(token)~="integer") then
            return denied("DENIED","begin")
        end

        busy=true
        local phase,code="begin","DENIED"
        local ok,value=pcall(atomic,function()
            assert(live(token,phase))
            assert(authorize(guard,{operation=name,handle=handle},token)==true)
            assert(live(token,phase))
            assert(validate(provider,handle,name)==true)
            assert(live(token,phase))
            phase,code="operation","IO"
            local result=invoke(provider,name,handle)
            phase,code="delivery","DENIED"
            assert(live(token,phase))
            code="INTEGRITY"
            if definition.result=="boolean" then
                assert(type(result)=="boolean")
                return result
            end
            local digits=definition.digits
            assert(math.type(result)=="integer" and result>=0 and result<10^digits)
            return string.format("%0"..digits.."d",result)
        end)
        busy=false
        if retiring then
            retire()
            return denied("DENIED",phase)
        end
        -- Never return a message or exception object from a provider or guard.
        if not ok then return denied(code,phase) end
        return true,value
    end
    return owner
end
return M
