local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath="./build/?.so;"..package.cpath
local p=require("persist")
local mode,path,binary=arg[1],arg[2],arg[3]=="binary"
local function fails(code,f)
    local ok,msg=pcall(f)
    assert(not ok and tostring(msg):find("PERSIST."..code,1,true),tostring(msg))
end
local opts={provider=mode,layout=binary and "binary" or "classic",scope="test"}
local db=p.open(path,opts)
local schema={indexes={"peer","label",{name="inbox",fields={"account","archived","activity"}}}}
if binary then
    schema.slot=1
    schema.fields={{"peer","integer"},{"label","bytes"},{"account","integer"},{"archived","boolean"},
        {"activity","integer"},{"unread","boolean"},{"extra","bytes","optional"}}
end
local c=db:collection("messages",schema)
local function fill(i,r)
    r.id,r.peer,r.account=i,i*10,1
    r.archived,r.activity,r.unread=false,i//3,i%2==1
    r.label=string.char(65+i%3).."\0"..string.char(255)..i
end
c:insertMany(36,fill)
local q=c:where("account",1):where("archived",false):orderByDescending("activity")
    :thenByDescending("id"):select({"id","unread","extra"}):requireIndex():requireBounded(64):withStats()
local plan=q:explain()
assert(plan.index=="inbox" and #plan.equalityPrefix==2 and plan.seek)
local a=q:page(12)
local b=q:after(a.next):page(12)
local z=q:after(b.next):page(12)
assert(not a.previous and not z.next and b.stats.visited==13 and b.stats.primaryFetches==13)
for i=1,12 do
    assert(a.rows[i].id==37-i and b.rows[i].id==25-i and z.rows[i].id==13-i)
    assert(q:before(z.previous):page(12).rows[i].id==25-i)
end
assert(a.rows[1].unread==false and a.rows[1].extra==nil)
assert(q:take(4):count()==4 and q:take(0):first()==nil)
assert(c:startsWith("label","A\0\255"):count()==12 and c:startsWith("label",""):count()==36)
assert(c:between("peer",10,30):count()==3)
assert(c:between("peer",10,30,{includeLow=false,includeHigh=false}):count()==1)
assert(c:between("peer",10,30):orderByDescending("peer"):first().id==3)
fails("RANGE",function() c:between("peer",30,10) end)
fails("BUDGET",function() q:where("peer",10):requireBounded(4):page(1) end)
fails("BUDGET",function() q:requireBounded(12):page(12) end)
fails("TOKEN",function() q:select({"id"}):after(a.next):page(12) end)
fails("TOKEN",function() q:before(a.next):page(12) end)
fails("PAGE",function() q:take(2):page(3) end)
fails("PAGE",function() q:page(0) end)
fails("PAGE",function() q:page(129) end)
fails("PLAN",function() q:thenBy("id"):page(12) end)
fails("PROJECTION",function() q:select({"id","id"}) end)
local many=c:getMany({2,90,2})
assert(many[1].found and not many[2].found and many[3].value.id==2 and many[1].value~=many[3].value)
local keys=db:collection("batchKeys",binary and {slot=2,fields={{"label","bytes"}}} or {})
local low,high,text=-2147483647-1,2147483647,"id\0suffix"
for _,id in ipairs({low,high,text}) do keys:insert({id=id,label="present"}) end
local batch,stats=keys:getMany({high,low,text,0,high},{stats=true})
assert(batch[1].value.id==high and batch[2].value.id==low and batch[3].value.id==text)
assert(not batch[4].found and batch[4].id==0 and batch[5].value~=batch[1].value)
assert(stats.lookups==5 and stats.found==4 and stats.decodedBytes>0 and stats.physicalBytes==false)
fails("INTEGER",function() keys:getMany({1.25}) end)
fails("ID",function() keys:getMany({false}) end)

assert(not pcall(db.transaction,db,function() c:update(36,{archived=true}) error("rollback") end))
assert(q:first().id==36)
local row,revision=c:getWithRevision(36)
assert(row.id==36 and revision>0)
c:updateIf(36,{archived=true},revision)
fails("CONFLICT",function() c:deleteIf(36,revision) end)
fails("STALE",function() q:after(a.next):page(12) end)
assert(q:first().id==35)
local _,rev=c:getWithRevision(35)
c:deleteIf(35,rev)
assert(q:first().id==34)
assert(db:capabilities().seek)
db:close()
if mode~="memory" then
    db=p.open(path,opts)
    fails("SCHEMA",function() db:collection("messages",binary and {slot=1,fields=schema.fields} or {}) end)
    c=db:collection("messages",schema)
    assert(c:where("account",1):where("archived",false):orderByDescending("activity"):first().id==34)
    db:close()
end
print("PASS SDK contract",mode,opts.layout)
