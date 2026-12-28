-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
-- Seeded independent model. Mix deletion, replacement and index movement.
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local persist=require("persist")
local provider=arg[1]
local db=persist.open(arg[2],{provider=provider})
local c=declare(db,"model",{indexes={"rank","bucket"}})
local rows={}
local seed=123
local function rand(n)
    seed=(seed*109+31)%32749
    return seed%n
end
local last,latest={},nil
local q=c:where("bucket",1):orderByDescending("rank"):take(8)
q:subscribe(function(d) latest=d end)
local function view()
    local list={}
    for _,v in pairs(rows) do
        if v.bucket==1 then list[#list+1]=v end
    end
    table.sort(list,function(a,b)
        if a.rank==b.rank then return a.id>b.id end
        return a.rank>b.rank
    end)
    while #list>8 do table.remove(list) end
    return list
end
local function compare(old,new,change)
    local a,b={},{}
    for _,v in ipairs(old) do a[v.id]=v.rank end
    for _,v in ipairs(new) do b[v.id]=v.rank end
    local added,removed,updated=0,0,0
    for id,r in pairs(a) do
        if b[id]==nil then removed=removed+1
        elseif b[id]~=r then updated=updated+1 end
    end
    for id in pairs(b) do if a[id]==nil then added=added+1 end end
    if added+removed+updated==0 then assert(not change)
    else
        assert(#change.added==added and #change.removed==removed and #change.updated==updated)
    end
end
local rounds=tonumber(arg[3]) or 200
for step=1,rounds do
    db:transaction(function()
        for _=1,5 do
            local id=rand(50)-25
            if rows[id] and rand(3)==0 then
                c:delete(id)
                rows[id]=nil
            else
                local row={id=id,bucket=rand(3),rank=rand(11)-5}
                if rows[id] then c:update(id,row) else c:insert(row) end
                rows[id]=row
            end
        end
    end)
    latest=nil
    db:dispatch()
    assert(#db.errors==0)
    local expected=view()
    compare(last,expected,latest)
    last=expected
    local got=q:toTable()
    assert(#got==#expected)
    for i,v in ipairs(expected) do assert(got[i].id==v.id and got[i].rank==v.rank) end
end
db:close()
print("PASS model "..provider.." "..(rounds*5).." edits")
