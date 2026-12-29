-- An unordered declarative primary equality has at most one candidate.
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local provider,path,layout,key=table.unpack(arg)
local opts={provider=provider,layout=layout}
if provider=="memory" then opts.tuner=require("persist.tuner").new() end
local gets,cursors,failRead=0,0,false
if provider=="cursor" then
    opts.provider={open=function()
        local env=require("persist.providers.memory").open()
        local begin=env.begin
        function env:begin(write)
            local tx=begin(self,write)
            tx.seek=nil
            local get,cursor=tx.get,tx.cursor
            function tx:get(k)
                gets=gets+1
                if failRead then error("test read failure") end
                return get(self,k)
            end
            function tx:cursor(...)
                cursors=cursors+1
                return cursor(self,...)
            end
            return tx
        end
        return env
    end}
end
if key then opts.encryption={keyFile=key}; opts.compression="lz4" end
if path=="-" then path=nil end
local db=p.open(path,opts)
local schema={indexes={"archived","folder"}}
if layout=="binary" then
    schema.slot=1
    schema.fields={{"archived","boolean"},{"folder","integer"}}
end
local c=db:create("messages",schema)
db:transaction(function()
    for i=1,100 do c:insert({id=i,archived=i==100,folder=i%3}) end
    c:insert({id="s\0",archived=false,folder=1})
    c:insert({id="s\0x",archived=true,folder=1})
end)
local function check(collection,id,expected,exists,stats)
    for _,first in ipairs({"archived","id"}) do
        local q=first=="archived" and collection:where("archived",false):where("id",id)
            or collection:where("id",id):where("archived",false)
        q=q:requireIndex()
        if stats then q=q:withStats():requireBounded(1) end
        local plan=q:explain()
        assert(plan.index=="id" and not plan.scan and plan.residual==1 and
            #plan.equalityPrefix==1 and plan.equalityPrefix[1]=="id",tostring(plan.index))
        local rows,measured=q:toTable()
        assert(#rows==(expected and 1 or 0))
        if expected then assert(rows[1].id==id and rows[1].archived==false) end
        if stats then
            assert(measured.visited==(exists and 1 or 0) and measured.primaryFetches==0)
            assert(plan.seek==(provider~="cursor"))
        end
    end
end
for _,stats in ipairs({false,true}) do
    check(c,99,true,true,stats)
    check(c,100,false,true,stats)
    check(c,101,false,false,stats)
    check(c,"s\0",true,true,stats)
    check(c,"s\0x",false,true,stats)
    local q=c:where("archived",false):where("folder",1)
    local reverse=c:where("folder",1):where("archived",false)
    local mixed=c:where("archived",false):where(function() return true end):where("id",99)
    if stats then q=q:withStats(); reverse=reverse:withStats(); mixed=mixed:withStats() end
    assert(q:explain().index=="archived" and reverse:explain().index=="folder")
    assert(mixed:explain().index=="archived")
end
local ordered=c:where("id",99):where("archived",false):orderBy("folder")
assert(ordered:explain().index=="folder" and ordered:first().id==99)
if provider~="cursor" then
    assert(ordered:withStats():explain().index=="folder")
    if layout=="binary" then
        local other=db:create("threads",{slot=2,fields=schema.fields,
            indexes={{name="state",fields={"archived","folder"},compact=true}}})
        other:insert({id=1,archived=false,folder=3})
        local q=other:where("archived",false):where("folder",3):where("id",1)
        assert(q:explain().index=="id" and q:first().id==1)
    end
end
-- A cursor-only provider can still retrieve a complete key with get.
if provider=="cursor" then
    local q=c:where("archived",false):where("id",99)
    local rejected=c:where("id",100):where("archived",false)
    local missing=c:where("id",101)
    gets,cursors=0,0
    assert(q:first().id==99 and q:select("archived"):first()==false)
    assert(not rejected:first() and not missing:first())
    assert(q:count()==1 and rejected:count()==0 and not missing:any())
    assert(q:each(function(row,id) assert(row.id==99 and id==99) end)==1)
    assert(#q:select({"id","folder"}):toTable()==1)
    local rows,stats=rejected:withStats():requireBounded(1):toTable()
    assert(#rows==0 and stats.visited==1 and stats.returned==0 and stats.decodedBytes>0)
    assert(gets==10 and cursors==0,("gets=%d cursors=%d"):format(gets,cursors))
    assert(not q:take(0):first() and #q:take(0):withStats():toTable()==0 and gets==10)
    failRead=true
    assert(not pcall(function() q:first() end))
    failRead=false
    assert(q:first().id==99)
    local before=cursors
    assert(c:where("id",99):where(function(row) return row.folder==0 end):first().id==99)
    assert(cursors==before+1)
end
local exact=c:where("id",99)
local ok,err=pcall(function() exact:each(function() coroutine.yield() end) end)
assert(not ok and tostring(err):match("PERSIST.YIELD"))
assert(exact:first().id==99)
if opts.tuner then
    local seen=false
    for _,item in ipairs(opts.tuner:snapshot().queries) do
        if item.path=="point" then
            assert(item.index=="id" and item.measured>0 and item.visited>=item.returned)
            seen=true
        end
    end
    assert(seen)
end
assert(not exact:where("id",100):first() and not exact:where("id",100):withStats():first())
assert(not c:where("id",false):first())
assert(exact:select("archived"):first()==false)
assert(not pcall(function() exact:select("absent"):first() end))
assert(not exact:take(0):first() and exact:take(1):first().id==99)
assert(exact:select(function(row) return row.folder end):first()==0)
if provider~="cursor" then
    local pg=exact:withStats():page(1)
    assert(#pg.rows==1 and pg.rows[1].id==99 and not pg.next and not pg.previous)
end
db:close()
print("PASS unordered primary equality",provider,layout)
