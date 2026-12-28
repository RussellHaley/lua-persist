-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local p=require("persist")
local fields={{"stamp","integer"},{"body","bytes"},{"flag","boolean","optional"}}
local function cfg(kind)
    return {slot=1,codec=kind,fields=fields,indexes={"stamp","body"}}
end
local provider,path=arg[1],arg[2]
for _,kind in ipairs({"legacy","compact","msgpack","cbor"}) do
    local file=path..kind
    local function open()
        local d=p.open(file,{layout="binary",provider=provider})
        local c=declare(d,"messages",cfg(kind))
        assert(not pcall(d.collection,d,"clash",cfg(kind)))
        return d,c
    end
    local d,c=open()
    local ids={-2147483647-1,-1,0,255,2147483647,"","a","a\0","a\0\255","a\255","\255"}
    local function verify()
        local ordered=c:orderBy("id"):toTable()
        assert(#ordered==#ids)
        for i,k in ipairs(ids) do
            assert(ordered[i].id==k and c:get(k).body=="\255\0"..i)
            assert(c:where("body","\255\0"..i):first().id==k)
        end
        assert(c:orderByDescending("stamp"):first().id==ids[#ids])
        assert(c:where("stamp",1):first().flag==false)
        assert(c:get(255).flag==nil and c:get(-1).flag==true)
    end
    if kind=="compact" then
        for _,bad in ipairs({{{"v","integer","typo"}},{{"v","bytes",more=true}},
                             {{ "v","boolean","optional"}}}) do
            assert(not pcall(d.collection,d,"bad",{slot=5,fields=bad,indexes={"v"}}))
        end
    end
    local added=0
    c:subscribe(function(e) added=added+#e.added end)
    d:transaction(function()
        for i,k in ipairs(ids) do
            local row={id=k,stamp=i,body="\255\0"..i}
            if i~=4 then row.flag=i%2==0 end
            c:insert(row)
        end
    end)
    d:dispatch()
    assert(added==#ids)
    verify()
    if kind=="compact" then
        assert(not pcall(c.update,c,0,{extra=1}))
        assert(not pcall(c.update,c,0,{stamp=1.5}))
        assert(not pcall(c.update,c,0,{flag=0}))
    end
    c:update(0,{stamp=100,body="changed"})
    assert(not c:where("stamp",3):any() and c:where("body","changed"):first().id==0)
    c:delete(0)
    assert(not c:get(0) and not c:where("stamp",100):any())
    c:insert({id=0,stamp=3,body="\255\0"..3,flag=false})
    d:close()
    if provider~="memory" then
        assert(not pcall(p.open,file,{provider=provider}))
        d,c=open()
        local wrong=cfg(kind)
        wrong.version=2
        assert(not pcall(d.collection,d,"messages",wrong))
        verify()
        d:close()
    end
end
local old=p.open(path.."old",{provider=provider})
local src=declare(old,"messages",{indexes={"stamp"}})
for i=1,24 do src:insert({id=i,body="test\0"..i,stamp=-i}) end
local names={"messages"}
if provider=="sqlite" then
    -- Two SQLite connections can exceed the process-wide 256 KiB heap.
    local staging=p.open(path.."stage",{provider="tree"})
    local staged=declare(staging,"messages")
    assert(require("persist.migrate")(old,staging,names,7).messages==24)
    old:close()
    old,src=staging,staged
end
local copy=require("persist.migrate")
local function destination()
    local d=p.open(path.."new",{provider=provider,layout="binary"})
    return d,declare(d,"messages",cfg("compact"))
end
local new,c=destination()
assert(copy(old,new,names,7).messages==24)
assert(not pcall(copy,old,new,names))
if provider~="memory" then new:close() new,c=destination() end
assert(c:where("stamp",-24):first().body=="test\0"..24)
assert(src:count()==24 and c:count()==24)
new:close()
old:close()
print("PASS records "..provider)
