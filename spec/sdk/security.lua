local persist=require("persist")
local opens=0
local provider={open=function()
    opens=opens+1
    return require("persist.providers.memory").open()
end}

local function rejected(profile,code)
    local ok,err=persist.tryOpen(nil,{provider=provider,security=profile})
    assert(not ok and err.code==code and err.phase=="open")
    assert(opens==0)
end
for _,profile in ipairs({"private","sensitive","secret"}) do
    rejected(profile,"SECURITY_UNAVAILABLE")
end
for _,profile in ipairs({"unknown","",false,42,{}}) do
    rejected(profile,"SECURITY_PROFILE")
end
for _,profile in ipairs({false,"standard"}) do
    local opts={provider=provider}
    if profile then opts.security=profile end
    local db=persist.open(nil,opts)
    assert(db:capabilities().securityProfile=="standard")
    local items=db:collection("items")
    items:insert({id=1,value="example"})
    assert(items:get(1).value=="example")
    db:close()
end
assert(opens==2)
print("PASS security profile admission and standard compatibility")
