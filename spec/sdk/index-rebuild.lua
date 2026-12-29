local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local persist=require("persist")
local rebuild=require("persist.index_rebuild")

local provider,path,layout,key,phase=table.unpack(arg)
local binary=layout=="binary"
local options={provider=provider,layout=layout}
if key then
    options.compression="lz4"
    options.encryption={keyFile=key}
end
local schema={indexes={"rank",{name="rankGroup",fields={"rank","group"},compact=binary or nil}}}
if binary then
    schema.slot=2
    schema.fields={{"rank","integer"},{"group","integer"},{"label","bytes"}}
    schema.cover={rank={"label"}}
end

local function fails(code,fn,...)
    local ok,err=pcall(fn,...)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end

local function open()
    return persist.open(path,options)
end

local function check(c)
    assert(c:count()==137)
    assert(c:where("rank",3):count()==20)
    assert(c:where("rank",3):where("group",0):count()==7)
    assert(c:where("rank",3):select("label"):first()=="a\0b")
    local ordered=c:orderByDescending("rank"):take(4):select("rank"):toTable()
    assert(#ordered==4 and ordered[1]==6 and ordered[4]==6)
end

local function finish(db,c,index,triangle)
    local completed,switched
    local old
    if not rebuild.status(db).published then
        old=index=="rank" and c:_secondary("rank") or c.compounds[1].prefix
    end
    local function hasPrefix(prefix)
        return db:_read(function(t)
            local k=t:seek(prefix,false,false)
            return k and k:sub(1,#prefix)==prefix
        end)
    end
    repeat
        local result=rebuild.step(db,{rows=5,bytes=2048})
        assert(result.rows<=5 and result.bytes<=2048)
        if result.published and not switched then
            switched=true
            if old then assert(hasPrefix(old)) end
            check(c)
            assert(result.built==137 and result.verified==137)
            fails("INDEX_MAINTENANCE",c.insert,c,{id=200,rank=3,group=0,label="write"})
            if triangle then
                assert(index=="rank" and c:_secondary("rank"):sub(1,1)=="X")
            end
        end
        completed=result.done
    until completed
    assert(switched and not rebuild.status(db))
    if old then assert(not hasPrefix(old)) end
end

local db=open()
if phase=="cutover" then
    local status=assert(rebuild.status(db))
    assert(status.phase=="verify" and status.verified==137 and not status.published)
    rebuild.step(db,{rows=1})
    error("fault hook did not terminate the process")
end
if phase=="verify" or phase=="cleanup" then
    local c=db:collection("items")
    local status=assert(rebuild.status(db))
    assert(status.phase==phase and status.published==(phase=="cleanup"))
    check(c)
    finish(db,c,"rank",true)
    db:close()
    print("PASS encrypted rebuild recovery",phase)
    return
end

local c=db:create("items",schema)
local other=db:create("untouched",binary and {slot=3,fields={{"payload","bytes"}}} or {})
other:insert({id=1,payload="untouched"})
for first=1,137,11 do
    db:transaction(function()
        for i=first,math.min(first+10,137) do
            local id=i==1 and "a\0b" or i-70
            c:insert({id=id,rank=i%7,group=i%3,label="a\0b"})
        end
    end)
end
check(c)

if phase=="prepare-cutover" then
    local state=rebuild.start(db,"items","rank")
    repeat state=rebuild.step(db,{rows=137}) until state.phase=="verify"
    state=rebuild.step(db,{rows=137})
    assert(state.phase=="verify" and state.verified==137)
    db:close()
    return
end

if phase then
    rebuild.start(db,"items","rank",{mode="sorted"})
    local result
    repeat
        result=rebuild.step(db,{rows=7,bytes=2048})
    until result.phase==phase:gsub("^exit%-","")
    os.exit(83,false)
end

fails("NO_INDEX",rebuild.start,db,"items","missing")
fails("INDEX_REBUILD",rebuild.start,db,"items","rank",{mode=false})
if provider=="tree" then
    rebuild.start(db,"items","rank")
    local result
    repeat result=rebuild.step(db,{rows=11}) until result.phase=="verify"
    local t=db.env:begin(true)
    local target="X"..c:_originalIndex("rank"):sub(2)
    t:put(target..c.key(98)..c.key(999),"unexpected")
    t:commit()
    local ok,err
    repeat ok,err=pcall(rebuild.step,db,{rows=11}) until not ok
    assert(tostring(err):find("PERSIST.VERIFY",1,true),tostring(err))
    assert(not rebuild.status(db).published and c:_secondary("rank"):sub(1,1)=="x")
    check(c)
    rebuild.cancel(db)
    repeat result=rebuild.step(db,{rows=11}) until result.done
end
rebuild.start(db,"items","rank",{mode="sorted"})
fails("OVERSIZED",rebuild.step,db,{rows=1,bytes=1})
fails("BUDGET",rebuild.step,db,{rows=false})
assert(rebuild.status(db).built==0)
assert(rebuild.step(db,{rows=4,bytes=2048}).built==4)
assert(rebuild.cancel(db).cancelled)
local cancelled
repeat cancelled=rebuild.step(db,{rows=1}) until cancelled.done
assert(cancelled.cancelled and not cancelled.published and c:_secondary("rank"):sub(1,1)=="x")
check(c)

rebuild.start(db,"items","rank",{mode="sorted"})
assert(rebuild.step(db,{rows=11}).built==11)
db:close()
db=open()
c=db:collection("items")
assert(rebuild.status(db).built==11 and c:_secondary("rank"):sub(1,1)=="x")
check(c)
fails("INDEX_MAINTENANCE",db.transaction,db,function() end)
fails("INDEX_MAINTENANCE",db.create,db,"new")
fails("INDEX_MAINTENANCE",db.dispatch,db)
fails("INDEX_MAINTENANCE",db.compactStep,db)
finish(db,c,"rank",true)
assert(db:collection("untouched"):get(1).payload=="untouched")
db:close()
db=open()
c=db:collection("items")
assert(c:_secondary("rank"):sub(1,1)=="X")
check(c)
rebuild.start(db,"items","rankGroup",{mode="direct"})
finish(db,c,"rankGroup")
assert(c.compounds[1].prefix:match("^[YZ]"))
c:insert({id=200,rank=3,group=0,label="new"})
assert(c:where("rank",3):where("group",0):count()==8)
c:update(200,{rank=5,group=1})
assert(c:where("rank",3):where("group",0):count()==7)
assert(c:where("rank",5):where("group",1):count()==7)
c:delete(200)
check(c)
rebuild.start(db,"items","rank",{mode="direct"})
finish(db,c,"rank")
assert(c:_secondary("rank"):sub(1,1)=="x")
check(c)
if binary then
    local plain=db:create("plain",{slot=4,indexes={"rank"},fields={{"rank","integer"}}})
    plain:insert({id=300,rank=1})
    rebuild.start(db,"plain","rank")
    local result
    repeat result=rebuild.step(db) until result.done
    plain:insertMany(2,function(i,row) row.id,row.rank=300+i,1 end)
    assert(plain:where("rank",1):count()==3)
    assert(plain:orderBy("rank"):take(3):select("rank"):toTable()[3]==1)
end
db:close()
print("PASS index-only rebuild",provider,layout)
