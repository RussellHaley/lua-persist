-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua;"..package.path
package.cpath="./build/?.so;"..package.cpath
local persist=require("persist")
local codec=require("persist.codec")
local provider,path,layout=arg[1],arg[2],arg[3]
local binary=layout=="binary"
local function fails(code,fn)
    local ok,err=pcall(fn)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
local function same(a,b)
    assert(math.type(a)=="float" and string.pack(">d",a)==string.pack(">d",b))
end
local exact=1.25
local values={exact,1.0,-0.0,0.0,math.huge,-math.huge,0/0,2^-149}
for _,value in ipairs(values) do same(codec.decode(codec.encode(value)),value) end
assert(codec.encode(1)=="i\0\0\0\1" and math.type(codec.decode("i\0\0\0\1"))=="integer")
assert(codec.encode(exact)=="d\63\244\0\0\0\0\0\0")
fails("INTEGER",function() codec.key(1.25) end)
fails("INTEGER",function() codec.encode({[1.25]=true}) end)

local opts={provider=provider,layout=layout}
local compact={slot=1,indexes={"stamp"},fields={{"stamp","integer"},{"reading","float"},
    {"baseline","float","optional"}},cover={stamp={"reading","baseline"}}}
local legacy={slot=2,codec="legacy"}
local schema=binary and compact or {indexes={"stamp"}}
local db=persist.open(path,opts)
local c=declare(db,"samples",schema)
if binary then
    fails("FLOAT_INDEX",function()
        declare(db,"invalid",{slot=3,indexes={"reading"},fields=compact.fields})
    end)
    if db:capabilities().compound then
        fails("FLOAT_INDEX",function()
            declare(db,"invalid",{slot=3,indexes={{name="compound",fields={"stamp","reading"}}},
                fields=compact.fields})
        end)
    end
    fails("FLOAT",function() c:insert({id=1,stamp=1,reading=1}) end)
    declare(db,"legacy",legacy):insert({id=1,data={reading=exact}})
end
for id,value in ipairs(values) do
    c:insert({id=id,stamp=id,reading=value})
end
assert(c:get(1).baseline==nil)
same(c:get(1).reading,exact)
same(c:getMany({3,2})[1].value.reading,-0.0)
same(c:where("stamp",3):select("reading"):first(),-0.0)
assert(c:where(function(row) return row.reading==exact end):first().id==1)
if binary then assert(c.decode(c.encode({rev=1,data={id=1,stamp=1,reading=exact}}),1).data.reading==exact) end
if binary and (provider=="tree" or provider=="mapped" or provider=="sqlite") then
    local native=require("lp_native")
    assert(native.compactFloat)
    local encode,decode=native.compact("d",{"reading"},1,{id=true,reading=true})
    local header=string.pack(">Bi4I2I2",1,1,1,0)
    assert(encode({rev=1,data={id=1,reading=exact}})==header..string.pack(">d",exact))
    same(decode(header..string.pack(">d",exact),1,"reading"),exact)
    fails("FORMAT",function() decode(header.."short",1) end)
    if string.packsize("n")==4 then
        -- Binary64 1 + 2^-52, manufactured without rounding in Lua first.
        local narrow=string.char(63,240,0,0,0,0,0,1)
        fails("FLOAT_RANGE",function() codec.decode("d"..narrow) end)
        fails("FLOAT_RANGE",function() decode(header..narrow,1) end)
    end
end
local _,before=c:getWithRevision(3)
assert(c:updateIf(3,{reading=-0.0},before)==before)
assert(c:updateIf(3,{reading=0.0},before)>before)
same(c:where("stamp",3):select("reading"):first(),0.0)
local _,nanRevision=c:getWithRevision(7)
assert(c:updateIf(7,{reading=c:get(7).reading},nanRevision)==nanRevision)
local draft=c:edit(2)
draft.reading=-2.5
persist.save(draft)
same(c:get(2).reading,-2.5)
assert(c:delete(8))
if provider~="memory" then
    db:close()
    db=persist.open(path,opts)
    c=declare(db,"samples",schema)
    if binary then same(declare(db,"legacy",legacy):get(1).data.reading,exact) end
end
same(c:get(1).reading,exact)
same(c:get(3).reading,0.0)
assert(c:get(8)==nil)
for id=4,7 do same(c:get(id).reading,values[id]) end
db:close()
print("PASS floating-point values",provider,layout)
