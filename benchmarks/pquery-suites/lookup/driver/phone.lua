-- This fragment runs after the historical 500 reads. Each timing population
-- uses the same deterministic 300 keys. Validate all rows inside the timer.
local function measure(name,fn,reps)
    local bytes=collectgarbage("count")
    local index=0
    for pass=1,reps do
        for i=1,300 do
            index=index+1
            local k=1+i*89%nc
            local start=clock_ns()
            fn(k)
            record_time(index,clock_ns()-start)
        end
    end
    finish_time(name,index)
    print("heap",name,collectgarbage("count")-bytes)
end
local function validate(row,k)
    assert(row.id==k and row.phone==k+1000000 and row.name=="Person "..k)
end
local function entire(k) validate(phone(k+1000000),k) end
measure("entry",entire,1)
local function build(k)
    local q=contacts:where("phone",k+1000000):requireIndex()
    assert(q.indexed and q.filters[1].value==k+1000000)
end
local prepared={}
for i=1,300 do
    local k=1+i*89%nc
    prepared[k]=contacts:where("phone",k+1000000):requireIndex()
end
local function execute(k) validate(prepared[k]:first(),k) end
for _,mode in ipairs({"auto","paused"}) do
    for i,f in ipairs({build,execute,entire}) do
        collectgarbage("collect")
        if mode=="paused" then collectgarbage("stop") end
        measure(({"construct","execute","complete"})[i].."_"..mode,f,mode=="paused" and 4 or 24)
        collectgarbage("restart")
    end
end
prepared=nil
collectgarbage("collect")
close()
print("PASS")
