-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local p=require("persist")
local provider,path=arg[1],arg[2]
local db=p.open(path,{provider=provider,layout="binary",notifications={residentChanges=1}})
local indexes={"group"}
if db:capabilities().compound then
    indexes[2]={name="byLabel",fields={"group","label"},compact=true}
end
local c=declare(db,"records",{slot=1,indexes=indexes,cover={group={"label","reading"}},
    counts={{group=0}},fields={{"group","integer"},{"label","bytes"},
        {"reading","float"},{"note","bytes","optional"},{"flag","boolean"}}})
local first,last,text=-2147483647-1,2147483647,"id\0suffix"
c:insertMany(4,function(i,r)
    r.id=({first,0,last,text})[i]
    r.group=i%2
    r.label=({"skip","start","skip","second"})[i]
    r.reading,r.flag=0.0,false
    if i==2 then r.note="original" end
end)

-- Function filters see the same detached row as the update callback.
-- Mutations on either side must not leak into the staged before-image.
local held={}
local q=c:where("group",0):where(function(r)
    assert(r.group==0)
    r.flag=true
    held[#held+1]=r
    return true
end):where("flag",true):startsWith("label","s")
local patch={}
assert(c:updateMany(q,function(r)
    local id=r.id
    assert(r==held[#held] and r.flag and c:get(id).flag==false)
    r.id,r.group,r.note=999,100,"local"
    patch.reading=id==0 and -0.0 or 1.5
    return patch
end)==2)
patch.reading=9.0
assert(#held==2 and held[1]~=held[2])
for _,r in ipairs(held) do r.reading,r.note=10.0,"later" end
assert(c:get(0).note=="original" and c:get(text).note==nil)
assert(c:get(first).group==1 and c:get(last).group==1)
local reads=c:where("group",0):select("reading"):toTable()
assert(#reads==2 and 1/reads[1]==-math.huge and reads[2]==1.5)
assert(c:where("group",0):count()==2)
assert(not c:get(0).flag and not c:get(text).flag)

-- A cover-only change, followed by changes to both index key types.
assert(c:updateMany(c:where("id",0),function() return {label="updated"} end)==1)
assert(c:where("group",0):select("label"):first()=="updated")
assert(c:updateMany(c:where("id",text),function() return {group=1,label="moved"} end)==1)
assert(c:where("group",0):count()==1 and c:where("group",1):count()==3)
if indexes[2] then
    assert(c:where("group",1):where("label","moved"):requireIndex():first().id==text)
end
for _,id in ipairs({first,0,last,text}) do c:_verifyEntries(c:get(id)) end

local rev=db.revision
assert(c:updateMany(c,function(r) return {group=r.group,reading=r.reading} end)==0)
assert(db.revision==rev)
db:transaction(function()
    assert(c:updateMany(c,function() return {flag=true} end)==4)
    assert(c:updateMany(c,function() return {flag=false} end)==4)
end)
assert(db.revision==rev and not c:get(text).flag)

local function reject(fn,code)
    local ok,err=pcall(c.updateMany,c,c,fn)
    assert(not ok and tostring(err):find(code,1,true),tostring(err))
    assert(db.revision==rev and not c:get(first).flag and c:get(0).group==0)
end
reject(function(r)
    return r.id==0 and {group=2.5} or {flag=true}
end,"PERSIST.INTEGER")
reject(function()
    return setmetatable({}, {__metatable=false,__pairs=function()
        local ok,err=pcall(c.update,c,0,{group=23})
        assert(not ok and tostring(err):find("PERSIST.READ_ONLY",1,true))
        return next,{flag=true}
    end})
end,"PERSIST.ABORTED")

-- A nested legacy value handed to a callback has no alias to stored data.
local nested=declare(db,"nested",{slot=2,codec="legacy"})
nested:insert({id=1,parts={value=7},label="old"})
local sample
assert(nested:updateMany(nested,function(r)
    sample=r.parts
    sample.value=8
    return {label="updated"}
end)==1)
sample.value=9
assert(nested:get(1).parts.value==7)

db:close()

-- Omitted and empty options must preserve nested writes at the same limit.
-- Revisit a staged row after promotion, then check atomic rollback too.
local options={provider=provider,layout="binary",notifications={maxChanges=257}}
db=p.open(path,options)
local imports=db:create("imports",{slot=3,fields={{"value","integer"}}})
for _,base in ipairs({0,300}) do
    local function insert(abort)
        local function fill(i,row)
            if i==257 then
                imports:update(base+1,{value=99})
                if abort then error("fill rollback") end
            end
            row.id,row.value=base+i,i
        end
        if base==0 then return imports:insertMany(257,fill) end
        return imports:insertMany(257,fill,{})
    end
    local before=db.revision
    local ok,err=pcall(insert,true)
    assert(not ok and tostring(err):find("fill rollback",1,true),tostring(err))
    assert(db.revision==before and not imports:get(base+1) and not imports:get(base+256))
    assert(insert(false)==257 and imports:get(base+1).value==99)
end
if provider~="memory" then
    db:close()
    db=p.open(path,options)
    imports=db:collection("imports")
end
assert(imports:count()==514 and imports:get(1).value==99 and imports:get(301).value==99)
db:close()
print("PASS bulk callback isolation, indexes and coalescing",provider)
