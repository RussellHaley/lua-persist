-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local p=require("persist")
local m=require("persist.maintenance")
local root=arg[1]
local function open(path)
    local d=p.open(path,{provider="file",layout="binary"})
    return d,declare(d,"items",{slot=1,fields={{"v","integer"}},
        indexes={"v"}}),path
end
local src=function() return open(root.."-source") end
local dst=function() return open(root.."-target") end
local budget={rows=2,visits=8,bytes=4096,reserve=function() return true end}
local links=function() return true end
local a,c=src()
for i=1,5 do c:insert({id=i,v=i%2}) end
a:close()
assert(not pcall(m.step,src,src,"same",budget,links))
local fail=true
local function interrupted()
    local db,col,id=dst()
    if fail then
        local transaction=db.transaction
        function db:transaction(fn)
            transaction(self,fn)
            error("lost acknowledgement")
        end
    end
    return db,col,id
end
assert(not pcall(m.step,src,interrupted,"recover",budget,links))
fail=false
local r
for i=1,100 do
    r=m.step(src,interrupted,"recover",budget,links)
    if r.verified then break end
end
assert(r.verified and r.rows==5)
local d,col=dst()
assert(col:count()==5)
local rows={}
col:where("v",1):orderBy("id"):each(function(row) rows[#rows+1]=row.id end)
assert(table.concat(rows,",")=="1,3,5")
d:close()
local empty=function() return open(root.."-empty") end
local candidate=function() return open(root.."-empty-target") end
for i=1,100 do
    r=m.step(empty,candidate,"empty",budget,links)
    if r.verified then break end
end
assert(r.verified and r.rows==0)
local ok=pcall(m.step,src,function()
    local db,cc,id= open(root.."-close")
    local close=db.close
    function db:close() close(self) error("close failed") end
    return db,cc,id
end,"close",budget,links)
assert(not ok)
print("PASS maintenance recovery")
