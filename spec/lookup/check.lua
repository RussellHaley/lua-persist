-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua"
package.cpath=root.."build/?.so;"..package.cpath
local p=require("persist")
local provider,path,key=arg[1],arg[2],arg[3]
local opts={layout="binary",provider=provider}
if key then opts.encryption={keyFile=key} opts.compression="lz4" end
local fields={{"phone","bytes"},{"name","bytes"},{"blocked","boolean"},{"memo","bytes","optional"}}
local function config()
    return {slot=2,indexes={"phone","blocked","name"},fields=fields,
        cover={phone={"name","blocked"},blocked={"name","phone","memo"}}}
end
local d,c
local function open()
    d=p.open(path,opts)
    c=declare(d,"contacts",config())
end
open()
for _,spec in ipairs({{bad={"name"}},{phone={"id"}},{phone={"typo"}},{phone={"name","name"}},{}}) do
    local cfg=config()
    cfg.slot=5
    cfg.cover=spec
    assert(not pcall(d.collection,d,"bad",cfg))
end
local phone="x\0\255"
local function q() return c:where("phone",phone):requireIndex() end
assert(q():first()==nil)
local keys={-2147483647-1,-42,0,2147483647,"","a","a\0\255","\255"}
for i,k in ipairs(keys) do
    c:insert({id=k,phone=phone,name="n"..i,blocked=i%2==0,memo="m"..i})
end
assert(not q():explain().covering and q():select("name"):explain().covering)
assert(c:where("blocked",false):explain().covering)
assert(q():select("blocked"):first()==false)
assert(q():take(0):first()==nil and q():count()==8)
assert(q():select("id"):first()==keys[1])
assert(q():where("name","n3"):first().id==0)
assert(q():where(function(r) return r.memo=="m4" end):first().id==keys[4])
assert(q():select(function(r) return r.memo end):first()=="m1")
assert(c:where("name","n1"):first().id==keys[1])
assert(c:where("phone","x"):first()==nil)
assert(c:where("blocked",false):first().id==keys[1])
assert(c:orderByDescending("phone"):take(3):select("name"):toTable()[1]=="n8")
assert(c:orderBy("phone"):take(1):toTable()[1].memo=="m1")
assert(c:orderBy("blocked"):take(8):toTable()[1].id==keys[1])
local edits=0
local sub=q():select("name"):take(1):subscribe(function() edits=edits+1 end)
d:dispatch()
local start=edits
local draft=c:edit(keys[1])
draft.name="new"
assert(q():select("name"):first()=="n1")
p.save(draft)
d:dispatch()
assert(edits==start+1 and q():select("name"):first()=="new")
sub:close()
assert(not pcall(d.transaction,d,function()
    c:update(keys[1],{name="rollback",memo="uncommitted"})
    assert(q():select("name"):first()=="rollback")
    error("rollback")
end))
assert(q():select("name"):first()=="new" and q():first().memo=="m1")
c:update(keys[1],{memo="changed"})
assert(q():first().memo=="changed" and c:where("blocked",false):first().memo=="changed")
c:update(keys[1],{phone="other",blocked=true})
assert(q():first().id==-42 and c:where("phone","other"):select("name"):first()=="new")
c:delete(-42)
assert(q():first().id==0)
c:insert({id=777,phone="absent",blocked=true,name="absent"})
assert(not pcall(function() c:where("phone","absent"):select("memo"):first() end))
if provider~="memory" then
    d:close()
    open()
    assert(q():select("name"):first()=="n3" and q():count()==6)
    local cfg=config()
    cfg.cover=nil
    assert(not pcall(d.collection,d,"contacts",cfg))
end
d:close()
print("PASS lookup "..provider)
