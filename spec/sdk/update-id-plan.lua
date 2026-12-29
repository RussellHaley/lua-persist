local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local provider,path,layout=table.unpack(arg)
local opts={provider=provider,layout=layout}
if arg[4] then opts.compression="lz4" opts.encryption={keyFile=arg[4]} opts.dirtyPages=32 end
local getCount,cursorCount=0,0
if provider=="cursor" then
    opts.provider={open=function()
        local env=require("persist.providers.memory").open()
        local begin=env.begin
        function env:begin(write)
            local tx=begin(self,write)
            tx.seek=nil
            local get,cursor=tx.get,tx.cursor
            function tx:get(k)
                getCount=getCount+1
                return get(self,k)
            end
            function tx:cursor(...)
                cursorCount=cursorCount+1
                return cursor(self,...)
            end
            return tx
        end
        return env
    end}
end
local db=p.open(path,opts)
local schema={indexes={"group"}}
if layout=="binary" then
    schema.slot=1
    schema.fields={{"group","integer"},{"value","integer"}}
end
local c=db:create("records",schema)
local ids={-2147483647-1,-1,1,2,3,4,5,6,2147483647,"a","a\0","a\0x","a\255","b"}
db:transaction(function()
    for _,id in ipairs(ids) do
        c:insert({id=id,group=id==3 and 2 or 1,value=0})
    end
end)

local function unexpected() error("unexpected callback") end
local function bump(row) return {value=row.value+1} end
local rev=db.revision
getCount,cursorCount=0,0
assert(c:updateMany(c:where("group",2):where("id",2),unexpected)==0)
assert(c:updateMany(c:where("id",1000),unexpected)==0)
assert(c:updateMany(c:where("id",string.rep("z",600)),unexpected)==0)
assert(c:updateMany(c:where("id",2):where("id",3),unexpected)==0)
assert(db.revision==rev)
if provider=="cursor" then assert(getCount==4 and cursorCount==0) end

-- Integer bounds must not wrap in a 32-bit Lua build. The text tail
-- follows the largest integer and must never be edited by this range.
local min,max=-2147483647-1,2147483647
local extremes={}
for _,id in ipairs({min,max}) do
    assert(c:updateMany(c:between("id",id,id),function(row)
        extremes[#extremes+1]=row.id
        return {value=row.value}
    end)==0)
end
assert(#extremes==2 and extremes[1]==min and extremes[2]==max)
assert(c:updateMany(c:between("id",max,max,{includeLow=false}),unexpected)==0)
assert(c:updateMany(c:between("id",min,min,{includeHigh=false}),unexpected)==0)
assert(db.revision==rev)

local retained
assert(c:updateMany(c:where("group",2):where("id",3),function(row)
    assert(row.id==3 and row.group==2)
    row.id,row.group=1000,9
    retained=row
    return {value=1}
end)==1)
retained.value=99
assert(c:get(3).group==2 and c:get(3).value==1 and c:get(1000)==nil)
assert(c:updateMany(c:where("id","a\0"),bump)==1)
assert(c:get("a").value==0 and c:get("a\0").value==1 and c:get("a\0x").value==0)

db:transaction(function()
    c:insert({id=1000,group=1,value=10})
    assert(c:updateMany(c:where("id",1000),bump)==1)
end)
assert(c:get(1000).value==11)
c:delete(1000)

local seen={}
local r=c:where("group",1):between("id",1,5,{includeLow=false,includeHigh=false})
assert(c:updateMany(r,function(row)
    seen[#seen+1]=row
    row.group=7
    return bump(row)
end)==2)
assert(#seen==2 and seen[1]~=seen[2] and seen[1].id==2 and seen[2].id==4)
assert(c:get(2).group==1 and c:get(4).group==1 and c:get(5).value==0)
assert(c:updateMany(c:between("id",4,4,{includeHigh=false}),unexpected)==0)
assert(c:updateMany(c:between("id",4,4,{includeLow=false}),unexpected)==0)
assert(c:updateMany(c:between("id",5,5),bump)==1)
assert(c:updateMany(c:between("id","a\0","a\255",{includeLow=false}),bump)==2)
assert(c:get("a\0").value==1 and c:get("a\0x").value==1 and c:get("a\255").value==1 and
    c:get("b").value==0)
assert(c:updateMany(c:between("id","a\255",string.rep("z",600)),bump)==2)
local long=string.rep("z",600)
assert(c:updateMany(c:between("id",long,long.."!"),unexpected)==0)

-- A predicate may observe every candidate and change the data seen by later
-- predicates. The updates must still address each candidate's stored ID.
local function changingId(q)
    local calls=0
    q=q(c:where(function(row)
        calls=calls+1
        row.id=12345
        return true
    end))
    assert(c:updateMany(q,function(row)
        assert(row.id==12345)
        return bump(row)
    end)==#ids)
    assert(calls==#ids and not c:get(12345))
end
changingId(function(q) return q:where("id",12345) end)
changingId(function(q) return q:between("id",12345,12345) end)
assert(c:get(6).value==2 and c:get("a\0").value==3)

rev=db.revision
local ok,err=pcall(c.updateMany,c,c:between("id",1,2),function(row)
    if row.id==2 then error("test rollback") end
    return bump(row)
end)
assert(not ok and tostring(err):find("test rollback",1,true))
assert(db.revision==rev and c:get(1).value==2)

if provider~="memory" and provider~="cursor" then
    local id=db:newJob()
    local q=c:where("group",1):between("id",2,6)
    local before={}
    for i=1,6 do before[i]=c:get(i).value end
    local success,reason=pcall(c.updateMany,c,q,bump,{
        job=id,chunkSize=2,onProgress=function(e)
            if e.status=="running" then error("interrupt test job") end
        end
    })
    assert(not success and tostring(reason):find("interrupt test job",1,true))
    local status=db:jobStatus(id)
    assert(status.examined==2 and status.completed==1 and status.status=="running")
    db:close()
    db=p.open(path,opts)
    c=db:collection("records")
    q=c:where("group",1):between("id",2,6)
    assert(c:updateMany(q,bump,{job=id,chunkSize=2})==4)
    status=db:jobStatus(id)
    assert(status.examined==5 and status.completed==4 and status.status=="completed")
    for i=1,6 do assert(c:get(i).value==before[i]+(i>=2 and i~=3 and 1 or 0)) end
    local exact=db:newJob()
    q=c:where("group",2):where("id",3)
    assert(c:updateMany(q,bump,{job=exact,chunkSize=1})==1)
    assert(db:jobStatus(exact).examined==1 and c:get(3).value==before[3]+1)
    assert(c:updateMany(q,unexpected,{job=exact,chunkSize=1})==1)
end
db:close()
print("PASS filtered primary updates",provider,layout)
