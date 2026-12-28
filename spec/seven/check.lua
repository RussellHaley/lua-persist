-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua"
if root=="./" then package.cpath="./build/study/?.so;./build/?.so" end
local p=require("persist")
local d=p.open(arg[1],{layout="binary",provider="tree",compression=arg[2],encryption=arg[3] and {keyFile=arg[3]}})
local c=declare(d,"rows",{slot=255,fields={{"stamp","integer"},{"text","bytes"},{"flag","boolean","optional"}},indexes={"stamp"}})
for batch=0,19 do
    d:transaction(function()
        for i=batch*25+1,batch*25+25 do
            c:insert({id=i,stamp=501-i,text=string.rep("a\0",i%200+50),flag=i%2==0})
        end
    end)
end
local q=c:orderByDescending("stamp")
for _,field in ipairs({"id","stamp","flag","text"}) do
    local a=q:select(field):toTable()
    local b=q:select(function(row) return row[field] end):toTable()
    assert(#a==500 and #b==500)
    for i=1,500 do assert(a[i]==b[i]) end
end
for _,order in ipairs({q,c:orderBy("stamp")}) do
    for _,size in ipairs({0,1,20,128,129,500}) do
        local rows=order:take(size):toTable()
        local ids=order:take(size):select("id"):toTable()
        local ref=order:take(size):select(function(row) return row.id end):toTable()
        assert(#ids==size and #rows==size)
        for i=1,size do assert(ids[i]==ref[i] and rows[i].id==ref[i]) end
    end
end
local strings=declare(d,"strings",{slot=7,fields={{"stamp","integer"}},indexes={"stamp"}})
local keys={"", "a\0\255", "\0", "\255", "a", -2147483647-1, 2147483647}
for i,k in ipairs(keys) do strings:insert({id=k,stamp=i}) end
local ids=strings:orderBy("stamp"):take(20):select("id"):toTable()
for i,k in ipairs(keys) do assert(ids[i]==k) end
local expired=d:_read(function(tx) return tx:cursor("r",true) end)
assert(not pcall(expired))
d:transaction(function()
    for i=50,149 do c:delete(i) end
    assert(q:count()==400)
end)
local a=c:orderBy("id"):select("id"):toTable()
local b=c:orderByDescending("id"):select("id"):toTable()
for i=1,400 do assert(a[i]==b[401-i] and a[i]==(i<50 and i or i+100)) end
assert(q:where("flag",true):select("id"):first()==2)
local row={rev=2147483647,data={id=1,stamp=-2147483647-1,text="t\0",flag=false}}
local ref=p.open(nil,{layout="binary"})
local portable=declare(ref,"rows",{slot=255,fields={{"stamp","integer"},{"text","bytes"},{"flag","boolean","optional"}},indexes={"stamp"}})
local raw=c.encode(row)
assert(raw==portable.encode(row))
for i=0,#raw-1 do assert(not pcall(c.read,raw:sub(1,i),1,"stamp")) end
assert(not pcall(c.read,raw.."x",1))
assert(c.read(raw,1,"flag")==false)
ref:close()
d:close()
print("PASS cursor, wire format and projections")
