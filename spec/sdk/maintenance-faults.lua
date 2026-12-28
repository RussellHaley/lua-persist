-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local p=require("persist")
local m=require("persist.maintenance")
local root=arg[1]
local budget={rows=1,visits=12,bytes=4096,reserve=function() return true end}
local links=function() return true end
local function open(path)
    local db=p.open(path,{provider="file",layout="binary"})
    return db,declare(db,"items",{slot=1,fields={{"a","integer"},{"b","bytes"}},
        indexes={"a",{name="ab",fields={"a","b"},compact=true}},
        cover={a={"b"}},counts={{a=1}}}),path
end
local src=function() return open(root.."-source") end
local a,c=src()
a:transaction(function()
    c:insert({id=-1,a=1,b="a"})
    c:insert({id=2,a=2,b="b"})
end)
a:close()
local function audit(dst)
    local state
    for i=1,100 do
        local done
        done,state=m.audit(src,dst,"fault",budget,links,state)
        if done then return true end
    end
    error("audit did not finish")
end
for _,fault in ipairs({"missing","swap","cover","extra","count","primary","slot"}) do
    local dst=function() return open(root.."-"..fault) end
    for i=1,100 do if m.step(src,dst,"fault",budget,links).verified then break end end
    assert(audit(dst))
    local db,c=dst()
    local t=db.env:begin(true)
    local nextKey=t:cursor("x",false)
    local k,v=nextKey()
    local k2,v2=nextKey()
    assert(k and k2)
    if fault=="missing" then t:del(k)
    elseif fault=="swap" then t:put(k,v2) t:put(k2,v)
    elseif fault=="cover" then t:put(k,v.."bad")
    elseif fault=="extra" then t:put("x"..c.tag.."bad","bad")
    elseif fault=="count" then t:put(c.countKey,string.pack(">i4",0))
    elseif fault=="primary" then t:put(c.prefix..c.key(99),t:get(c.prefix..c.key(-1)))
    elseif fault=="slot" then t:put("n"..c.tag,"other") end
    t:commit()
    db:close()
    assert(not pcall(audit,dst),fault)
end
assert(not pcall(m.step,src,function() return open(root.."-small") end,"fault",
    {rows=1,visits=1,bytes=1,reserve=function() return true end},links))
print("PASS maintenance audit faults")
