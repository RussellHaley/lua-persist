-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Classic file transactions must exceed the resident dirty-page budget.
package.path="./?.lua;./?/init.lua;"..package.path
local persist=require("persist")
local provider,path=arg[1],arg[2]
local opts={provider=provider,layout="classic",notifications={maxChanges=1000}}
if arg[3] then opts.compression,opts.mergeLeaves,opts.dirtyPages=arg[3],true,16 end
local function open()
    local db=persist.open(path,opts)
    return db,declare(db,"spill",{indexes={"group"}})
end
local function body(i) return ("%06d"):format(i)..("x"):rep(1300) end
local db,c=open()
db:transaction(function()
    for i=1,400 do c:insert({id=i,group=i%7,body=body(i)}) end
end)
assert(c:count()==400 and c:get(301).body==body(301))
local ok=pcall(db.transaction,db,function()
    for i=1,400 do c:update(i,{body=body(i+1000)}) end
    error("rollback")
end)
assert(not ok)
for i=1,400 do assert(c:get(i).body==body(i)) end
db:transaction(function()
    for i=1,400 do
        if i%3==0 then c:delete(i)
        else c:update(i,{body=body(i+1000)}) end
    end
end)
db:close()
db,c=open()
assert(c:count()==400-400//3)
for i=1,400 do
    local row=c:get(i)
    if i%3==0 then assert(row==nil) else assert(row.body==body(i+1000)) end
end
db:close()
print("PASS classic spill, rollback and reopen",provider)
