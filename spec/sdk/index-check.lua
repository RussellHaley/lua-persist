local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local persist=require("persist")
local index=require("persist.index")
local provider,path,layout,key=table.unpack(arg)
local binary=layout=="binary"
local options={provider=provider,layout=layout}
if key then
    options.compression="lz4"
    options.encryption={keyFile=key}
end
local schema={indexes={"rank",{name="rankGroup",fields={"rank","group"},compact=binary or nil}}}
if binary then
    schema.slot=1
    schema.fields={{"rank","integer"},{"group","integer"},{"label","bytes"}}
    schema.cover={rank={"label"}}
end
local function open() return persist.open(path,options) end
local function fails(code,fn,...)
    local ok,err=pcall(fn,...)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
local db=open()
local c=db:create("items",schema)
local emptySchema={indexes={"rank"}}
if binary then
    emptySchema.slot=2
    emptySchema.fields={{"rank","integer"}}
end
db:create("empty",emptySchema)
local n=37
for i=1,n do
    local id=i==1 and "a\0b" or i-19
    c:insert({id=id,rank=i%5,group=i%3,label="value\0"..i})
end
local target={collection="items",name="rank"}
local function list()
    local entries=index.list(db,"items")
    assert(#entries==2 and entries[1].name=="rank" and entries[2].name=="rankGroup")
    assert(entries[1].fields[1]=="rank" and #entries[1].fields==1)
    assert(entries[1].compact==false and entries[2].compact==binary)
    assert(entries[2].fields[1]=="rank" and entries[2].fields[2]=="group")
    if binary then assert(entries[1].cover[1]=="label") else assert(entries[1].cover==nil) end
    entries[1].fields[1]="changed"
    entries[2].fields[2]="changed"
    if binary then entries[1].cover[1]="changed" end
    entries[1].name="changed"
    local again=index.list(db,"items")
    assert(again[1].name=="rank" and again[1].fields[1]=="rank" and again[2].fields[2]=="group")
    if binary then assert(again[1].cover[1]=="label") end
end
-- Every check call must use a read transaction, including continuation calls.
local function readonly(fn,...)
    local env=db.env
    local guarded={}
    function guarded:begin(write,...)
        assert(not write,"index.check attempted a write transaction")
        return env:begin(write,...)
    end
    setmetatable(guarded,{__index=function(_,key)
        local value=env[key]
        if type(value)=="function" then
            return function(_,...) return value(env,...) end
        end
        return value
    end})
    local before=env.metrics and env:metrics()
    db.env=guarded
    local result=table.pack(pcall(fn,...))
    db.env=env
    if before then
        local after=env:metrics()
        assert(after.bytes==before.bytes and after.syncs==before.syncs)
    end
    if not result[1] then error(result[2],0) end
    return table.unpack(result,2,result.n)
end
local function finish(name,checkpoint,storeId)
    local report,steps=nil,0
    repeat
        report,checkpoint=readonly(index.check,db,{collection="items",name=name,storeId=storeId},
            {rows=3,bytes=8192},checkpoint)
        assert(report.rows<=3 and report.bytes<=8192)
        if not report.done then assert(type(checkpoint)=="string" and report.ok==nil) end
        steps=steps+1
        assert(steps<200)
    until report.done
    assert(checkpoint==nil)
    return report
end
local function healthy(name)
    local r=finish(name)
    assert(r.ok and r.primaryRows==n and r.indexEntries==n
        and r.missing==0 and r.unexpected==0 and r.wrongValue==0)
end
readonly(list)
if provider=="memory" or provider=="file" then
    db:close()
    print("PASS index list",provider,layout)
    return
end
local empty=readonly(index.check,db,{collection="empty",name="rank"},{rows=1,bytes=8192})
assert(empty.done and empty.ok and empty.primaryRows==0 and empty.indexEntries==0
    and empty.missing==0 and empty.unexpected==0 and empty.wrongValue==0)
healthy("rank")
healthy("rankGroup")
fails("OVERSIZED",readonly,index.check,db,target,{rows=1,bytes=1})
local labeled={collection="items",name="rank",storeId="store-a"}
local first,token=readonly(index.check,db,labeled,{rows=2,bytes=8192})
assert(not first.done and type(token)=="string")
local single=readonly(index.check,db,labeled,{rows=1,bytes=8192})
local limited,limitedToken=readonly(index.check,db,labeled,{rows=200,bytes=single.bytes})
assert(limited.rows==1 and limited.bytes==single.bytes and not limited.done)
assert(finish("rank",limitedToken,"store-a").ok)
fails("INDEX_CHECK_STALE",readonly,index.check,db,
    {collection="items",name="rank",storeId="store-b"},{rows=2},token)
fails("INDEX_CHECK_STALE",readonly,index.check,db,
    {collection="items",name="rankGroup",storeId="store-a"},{rows=2},token)
fails("INDEX_CHECK_STALE",readonly,index.check,db,labeled,{rows=2},token:sub(1,-2))
fails("INDEX_CHECK",readonly,index.check,db,
    {collection="items",name="rank",storeId=""},{rows=2})
db:close()
db=open()
c=db:collection("items")
local resumed=finish("rank",token,"store-a")
assert(resumed.ok and resumed.primaryRows==n and resumed.indexEntries==n)
c:update(0,{rank=3})
fails("INDEX_CHECK_STALE",readonly,index.check,db,labeled,{rows=2},token)
local row=c:get("a\0b")
local pk=c.prefix..c.key(row.id)
local expected=c:_buildIndexEntry("rank",nil,c:_secondary("rank"),row,pk)
local extra=c:_secondary("rank")..c.key(99)..c.key("ghost")
local t=db.env:begin(true)
t:del(expected)
t:put(extra,"unexpected")
t:commit()
local r=finish("rank")
assert(not r.ok and r.primaryRows==n and r.indexEntries==n
    and r.missing==1 and r.unexpected==1 and r.wrongValue==0)
t=db.env:begin(true)
t:put(expected,"bad-value")
t:del(extra)
t:commit()
r=finish("rank")
assert(not r.ok and r.indexEntries==n and r.missing==0 and r.unexpected==0 and r.wrongValue==1)
local rebuild=require("persist.index_rebuild")
rebuild.start(db,"items","rank")
repeat r=rebuild.step(db,{rows=5,bytes=8192}) until r.done
healthy("rank")
-- A compact compound stores an empty value for numeric IDs and a reference
-- for string IDs. Check both paths after repairing a damaged entry.
if binary then
    local spec=c.compounds[1]
    local numeric=c:get(0)
    local numericKey=c:_buildIndexEntry("rankGroup",spec,spec.prefix,numeric,c.prefix..c.key(0))
    t=db.env:begin(true)
    t:del(numericKey)
    t:commit()
    r=finish("rankGroup")
    assert(not r.ok and r.missing==1 and r.unexpected==0)
    rebuild.start(db,"items","rankGroup")
    repeat r=rebuild.step(db,{rows=5,bytes=8192}) until r.done
    healthy("rankGroup")
end
list()
db:close()
print("PASS index check",provider,layout)
