-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local path,n=arg[2],tonumber(arg[3]:match("^%d+"))
local p=require("persist")
local db=p.open(path,{provider="tree",compression="lz4",layout="binary"})
local rows=declare(db,"messages",{slot=2,indexes={"stamp"},fields={{"stamp","integer"},{"peer","integer"},{"read","boolean"},{"body","bytes"}}})
local body=("message "):rep(12)
for b=1,20 do
    db:transaction(function()
        for id=b*25-24,b*25 do rows:insert({id=id,stamp=id,read=false,peer=id%10,body=body}) end
    end)
end
local q=rows:orderByDescending("stamp"):take(20)
local calls=0
local function onChange(e)
    assert(#e.updated==1 and #e.moved==0 and #e.added==0 and #e.removed==0)
    calls=calls+1
end
for i=1,n do
    local query=arg[3]=="8d" and rows:orderByDescending("stamp"):take(20) or q
    query:subscribe(onChange)
end
local function timed(name,count,fn)
    begin_sample()
    for i=1,count do
        local start=clock_ns()
        fn(i)
        record_time(i,clock_ns()-start)
    end
    finish_time(name,count)
end
local function empty() end
timed("empty",500,function() db:_read(empty) end)
timed("snapshot",100,function() assert(#q:_snapshot(128)==20) end)
timed("observed",100,function(i)
    local id=i%2==0 and 500 or 1
    rows:update(id,{body=body..i})
    db:dispatch()
end)
assert(calls==n*50 and #db.errors==0)
usage(0,db.env:metrics().peakPages)
db:close()
print("PASS")
