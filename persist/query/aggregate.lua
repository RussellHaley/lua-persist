-- Single-pass scalar aggregates run through the input's own visitor.
local keys=require("persist.query.keys")
local check,finish,fieldName,callback=keys.check,keys.finish,keys.fieldName,keys.callback
local value,less=keys.value,keys.less
local M={}

local function aggregate(q,field,op)
    check(q)
    if field~=nil then fieldName(field) end
    local acc
    if op=="sum" then acc=0 end
    local _,stats=q:each(function(v)
        local x=value(v,field)
        if op=="sum" then
            assert(type(x)=="number","PERSIST.NUMBER")
            local total=acc+x
            if math.type(total)=="integer" then
                assert((x>=0 and total>=acc) or (x<0 and total<acc),"PERSIST.OVERFLOW")
            else
                assert(total~=math.huge and total~=-math.huge,"PERSIST.OVERFLOW")
            end
            acc=total
        elseif acc==nil then acc=x
        else
            assert(type(acc)==type(x),"PERSIST.TYPE")
            if (op=="min" and less(x,acc)) or (op=="max" and less(acc,x)) then acc=x end
        end
    end)
    return finish(acc,stats)
end
function M.sum(q,field) return aggregate(q,field,"sum") end
function M.min(q,field) return aggregate(q,field,"min") end
function M.max(q,field) return aggregate(q,field,"max") end
function M.all(q,fn)
    check(q)
    callback(fn)
    local result=true
    local _,stats=q:each(function(v,id)
        if not fn(v,id) then result=false return false end
    end)
    return finish(result,stats)
end
function M.reduce(q,acc,fn)
    check(q)
    callback(fn)
    local _,stats=q:each(function(v,id)
        acc=fn(acc,v,id)
        assert(acc~=nil,"PERSIST.NIL_RESULT")
    end)
    return finish(acc,stats)
end
return M
