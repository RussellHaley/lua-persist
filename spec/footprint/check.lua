-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local p=require("persist")
local provider,path=arg[1],arg[2]
local opts={provider=provider,layout="binary",notifications={maxChanges=256}}
local schema={slot=1,fields={{"i","integer"},{"b","boolean","optional"}},indexes={"i"}}
local d=p.open(path,opts)
local c=declare(d,"test",schema)
local borrowed
local function fill(i,r)
    assert(not next(r) and (not borrowed or borrowed==r))
    borrowed=r
    r.id,r.i=i,-i
    if i==1 then r.b=true end
end
assert(c:insertMany(0,fill)==0 and d.revision==0)
assert(not pcall(c.insertMany,c,257,fill))
assert(not pcall(c.insertMany,c,3,function(i,r)
    r.id,r.i=i,i
    if i==2 then error("stop") end
end))
assert(not c:any())
d:transaction(function()
    assert(c:insertMany(3,fill)==3)
    assert(c:get(1).b and c:get(2).b==nil and c:where("i",-3):first().id==3)
    c:update(2,{i=22})
    c:delete(3)
end)
borrowed.i=999
assert(c:count()==2 and not c:where("i",-2):any() and c:where("i",22):first().id==2)
assert(not pcall(d.transaction,d,function()
    assert(not pcall(c.insertMany,c,2,function(i,r) r.id,r.i=5-i*2,i end))
end))
assert(not c:get(3) and not c:get(4))
local rev=d.revision
d:transaction(function()
    c:delete(2)
    c:insert({id=2,i=22})
end)
assert(rev==d.revision)
d:close()
if provider~="memory" then
    d=p.open(path,opts)
    c=declare(d,"test",schema)
    assert(c:count()==2 and c:get(1).b and c:where("i",22):first().id==2)
    d:close()
end
local fmt=require("persist.intent")
local job={name="r",depth=2,revision=5,root=1,path={r=true,z=true},
    items={{id=-2147483647-1,operation="update"},{id="a\0b",operation="delete"},{id=2147483647,operation="insert"}}}
local raw=fmt.job(job)
assert(fmt.job(fmt.decode(raw,"Q"))==raw)
for i=1,#raw-1 do assert(not pcall(fmt.decode,raw:sub(1,i),"Q")) end
assert(not pcall(fmt.decode,raw.."x","Q"))
if provider~="memory" then
    local function open(compact)
        local db=p.open(path.."-jobs",{provider=provider,journal=true,compactJournal=compact})
        local rows=declare(db,"rows",{indexes={"name"}})
        db:reaction("audit",{watch=rows,writes={},version=1,run=function(ev)
            assert(#ev.items==2 and ev.items[1].operation=="insert")
            ev.items[1].id="overwritten"
        end})
        if db.blocked then db:resumeReactions() end
        return db,rows
    end
    for i=1,2 do
        local db,rows=open(i==2)
        rows:insertMany(2,function(j,r) r.id="s"..i..j r.name="a"..j end)
        assert(rows:where("name","a1"):count()==i)
        db:close()
    end
    local db=open(false)
    assert(#db.queue==2)
    db:dispatch()
    db:dispatch()
    assert(#db.queue==0 and #db.errors==0)
    db:close()
end
print("PASS bulk, staging and journal",provider)
