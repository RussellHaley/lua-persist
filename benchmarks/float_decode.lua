-- Resident compact decoder contract 1. Host runner invocation:
-- runner benchmarks/float_decode.lua forward|reverse
-- Run from the SDK root with build/host/?.so available.
-- TIME counts are batches of 1000 decodes, each cycling over 100 resident
-- payloads. GC is stopped only during each batch and collected before each
-- sample. Validation is outside the clock. No database is opened.
package.cpath="./build/host/?.so"
local native=require("lp_native")
assert(native.compact and native.compactFloat,"native binary64 support required")
local order=arg[1] or "forward"
assert(order=="forward" or order=="reverse")
local names={"stamp","value","active","label"}
local allowed={}
for _,name in ipairs(names) do allowed[name]=true end
-- Type strings contain one byte per field.
local kinds={"iibs","idbs"}
local enc,dec,payload,expected={},{},{},{}
for k=1,2 do
    enc[k],dec[k]=native.compact(kinds[k],names,1,allowed)
    payload[k]={}
end
for i=1,100 do
    local row={stamp=i,active=i%2==0,label="sample-"..i}
    expected[i]=row
    for k=1,2 do
        row.value=k==1 and i*4+1 or i+0.25
        payload[k][i]=enc[k]({rev=1,data=row})
    end
end
local function check(k,i,projected)
    local value,rev=dec[k](payload[k][i],i,projected and "value" or nil)
    local wanted=k==1 and i*4+1 or i+0.25
    local subtype=k==1 and "integer" or "float"
    if projected then
        assert(value==wanted and math.type(value)==subtype)
    else
        local row=expected[i]
        assert(rev==1 and value.id==i and value.stamp==row.stamp and
            value.active==row.active and value.label==row.label and
            value.value==wanted and math.type(value.value)==subtype)
    end
end
local phases={
    {"integer_scalar",1,true},{"float_scalar",2,true},
    {"integer_record",1,false},{"float_record",2,false},
}
local function phase(p)
    local name,k,projected=p[1],p[2],p[3]
    local decode,bytes=dec[k],payload[k]
    local field=projected and "value" or nil
    for i=1,100 do check(k,i,projected) end
    for sample=1,100 do
        collectgarbage("collect")
        collectgarbage("stop")
        local start=clock_ns()
        for pass=1,10 do
            for i=1,100 do
                decode(bytes[i],i,field)
            end
        end
        local elapsed=clock_ns()-start
        collectgarbage("restart")
        record_time(sample,elapsed)
    end
    finish_time(name,100)
end
if order=="forward" then
    for i=1,#phases do phase(phases[i]) end
else
    for i=#phases,1,-1 do phase(phases[i]) end
end
usage(0,0)
print("PASS")
