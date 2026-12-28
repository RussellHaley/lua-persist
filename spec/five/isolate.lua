-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Diagnostic only. Hold the SQLite KV database and transaction pattern fixed.
package.path="./?.lua;./?/init.lua"
package.cpath="./build/?.so"
local p=require("persist")
local codec=require("persist.codec")
local path=arg[1]
local db=p.open(path,{provider="sqlite"})
local m=declare(db,"messages",{indexes={"stamp"}})
local body=string.rep("message ",12)
for batch=1,400 do
    db:transaction(function()
        for i=batch*25-24,batch*25 do
            m:insert({id=i,stamp=i,peer=i%1000,body=body,read=false})
        end
    end)
end
db:close()
db=p.open(path,{provider="sqlite"})
m=declare(db,"messages",{indexes={"stamp"}})
local function read(k)
    local t=db.env:begin(false)
    local bytes=t:get(m.prefix..codec.key(k))
    t:abort()
    return bytes
end
local function check(r,k)
    assert(r.id==k and r.stamp==k and r.peer==k%1000 and not r.read and r.body==body)
end
local cases={
    {"encoded",function(k) assert(#read(k)>96) end},
    {"decoded",function(k) check(codec.decode(read(k)).data,k) end},
    {"collection",function(k) check(m:get(k),k) end}
}
for step=0,5 do
    for j=1,3 do
        local case=cases[1+(step+j-1)%3]
        local fn=case[2]
        for i=1,500 do
            local id=1+i*7919%10000
            local start=clock_ns()
            fn(id)
            record_time(i,clock_ns()-start)
        end
        finish_time(case[1],500)
    end
end
db:close()
print("PASS")
