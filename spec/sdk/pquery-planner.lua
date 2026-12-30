-- Exercise plan admission, partial coverage, bounded work and lazy loading.
package.cpath="./build/?.so;"..package.cpath
local persist=require("persist")
local provider,path=table.unpack(arg)
local db=persist.open(path,{provider=provider,layout="binary"})
assert(not package.loaded["persist.journal"])
local resumed,reason=pcall(db.resumeReactions,db)
assert(not resumed and tostring(reason):find("PERSIST.JOURNAL_STATE",1,true))
local contacts=db:create("contacts",{slot=1,fields={{"city","bytes"},{"name","bytes"}},
    indexes={"city"},cover={city={}}})
local fields={{"ref","integer"},{"flag","boolean"},{"other","integer"},{"body","bytes"}}
local entries=db:create("entries",{slot=2,fields=fields,indexes={"flag","other","ref",
    {name="inbox",fields={"ref","flag"},compact=true}},cover={other={"ref","flag"}}})
db:transaction(function()
    for i=1,170 do
        contacts:insert{id=i,city=i%2==1 and "One" or "Two",name="x"}
        entries:insert{id=i,ref=i,flag=i%5~=0,other=1,body="hello"}
    end
    entries:insert{id=171,ref=999,flag=false,other=1,body="last"}
end)
-- Ordered windows share the guarded reader dispatch with other reads.
local latest=entries:orderByDescending("ref"):take(20)
local rows=latest:toTable()
assert(#rows==20 and rows[1].id==171 and rows[20].id==152)
local refs=latest:select("ref"):toTable()
assert(#refs==20 and refs[1]==999 and refs[20]==152)
-- A staged compound collection still rejects unrestricted windows.
local admitted,why=pcall(function()
    db:transaction(function() latest:toTable() end)
end)
assert(not admitted and tostring(why):find("PERSIST.PLAN",1,true))
local scalar=entries:whereNot("flag",true):orderByDescending("id"):select("id")
assert(scalar:page(1).rows[1]==171 and not package.loaded["persist.query.relations"])
local city=contacts:where("city","One")
local q=entries:where("flag",true):where("ref",city):withStats()
local n,stats=q:count()
assert(n==68 and stats.bitmapRows==85 and stats.bitmapBytes<=4096)
local native=provider=="tree"
if native then assert(stats.primaryScan and stats.sampled==64 and stats.primaryFetches==0) end
local fixed,s=q:requireIndex():count()
assert(fixed==n and s.primaryFetches==136 and not s.primaryScan)
local sparse,ss=entries:where("flag",false):where("ref",city):withStats():count()
assert(sparse==17 and ss.primaryFetches==35 and not ss.primaryScan)
local cover=entries:where("other",1):where("ref",city):whereNot("flag",false):select("id"):withStats()
local ids,covered=cover:toTable()
assert(#ids==68 and covered.primaryFetches==0 and cover:explain().covering)
assert(not entries:where("other",1):whereNot("body","hello"):select("id"):explain().covering)
local missing=entries:where("ref",contacts:where("city","Nowhere")):select("id"):withStats()
local page=missing:page(1,{maxCandidates=2})
if native then assert(not page.next and page.stats.visited==0 and page.stats.indexChecks==1) end
local whole=entries:where("ref",contacts:where("city","Nowhere")):withStats():page(1)
assert(#whole.rows==0 and not whole.next)
if native then assert(whole.stats.visited==0 and whole.stats.indexChecks==1) end
local hits=entries:where("ref",city):withStats()
local full=hits:page(3,{maxCandidates=8})
assert(full.rows[1].body=="hello" and full.rows[3].id==5 and full.rows[1]~=full.rows[3])
local nextPage=hits:after(full.next):page(1,{maxCandidates=8})
assert(nextPage.rows[1].id==7 and full.rows[1].id==1)
local projected=hits:select({"id","body"}):page(2)
assert(projected.rows[2].id==3 and projected.rows[1].body=="hello" and not projected.rows[1].ref)
local scalarHit=hits:select("flag"):page(3)
assert(scalarHit.rows[3]==false)
local bounded=missing:requireBounded(3):page(1,{maxCandidates=2})
assert(bounded.next and bounded.stats.visited==2)
local calls=0
assert(#entries:where(function() calls=calls+1 return true end)
    :where("ref",contacts:where("city","Nowhere")):select("id"):toTable()==0 and calls==171)
local ok,err=pcall(function()
    entries:where("flag",contacts:where("city","Nowhere")):select("id"):page(1)
end)
assert(not ok and tostring(err):find("PERSIST.ID",1,true))
local absent=entries:whereNot("ref",contacts):select("id"):withStats()
local out,meta=absent:toTable()
assert(#out==1 and out[1]==171)
if native then assert(meta.relatedProbes==128 and meta.bitmapRows==170) end
local limited=absent:page(2,{maxCandidates=130})
assert(#limited.rows==0 and limited.next and not limited.stats.bitmapBytes)
assert(absent:after(limited.next):page(2,{maxCandidates=130}).rows[1]==171)
local caught=contacts:where("id",entries,"ref"):whereNot("id",entries:where("flag",true),"ref")
assert(#caught:select("id"):toTable()==34)
contacts:update(1,{city="Nowhere"})
assert(missing:page(1).rows[1]==1)
assert(q:count()==67)
-- The multi-relationship optimization is confined to compact PTree reads.
if native then
    local people=db:create("people",{slot=3,fields={{"city","bytes"}},indexes={"city"}})
    local flags=db:create("flags",{slot=4,fields={{"ok","boolean"}}})
    local posts=db:create("posts",{slot=5,fields={{"person","integer"},{"account","integer"},
        {"stamp","integer"},{"live","boolean"},{"text","bytes"}},indexes={"stamp","live"}})
    flags:insert{id=1,ok=true}
    flags:insert{id=2,ok=false}
    for start=1,1200,25 do
        db:transaction(function()
            for i=start,start+24 do
                people:insert{id=i,city=i%3==0 and "B" or "A"}
                posts:insert{id=i,person=i,account=i%2+1,stamp=i//4,live=true,text="p"..i}
            end
        end)
    end
    local eligible=posts:where("live",true):where("person",people:where("city","A"))
    local query=eligible:where("account",flags:where("ok",true)):withStats()
    local ordered=query:orderByDescending("stamp"):select("id")
    local function verify(odd)
        local ids,m=ordered:toTable()
        assert(#ids==400 and m.visited==1200 and m.bitmapRows==802)
        assert(m.relatedProbes>=1024 and m.relatedProbes<=1025 and m.bitmapBytes<=4096)
        local pos,held=0,nil
        local count,t=query:requireIndex():each(function(row)
            assert(row.id%2==odd and row.id%3~=0 and row.text=="p"..row.id)
            assert(not held or held~=row and held.text=="changed")
            pos=pos+1
            assert(ids[401-pos]==row.id)
            held=row
            row.text="changed"
        end)
        assert(count==400 and pos==400 and t.bitmapRows==802 and t.primaryFetches==1200)
    end
    verify(0)
    -- The bitmap handoff must respect the owner's collection policy.
    assert(not package.loaded["persist.journal"])
    local gc=collectgarbage
    local running=gc("isrunning")
    gc("stop")
    local ok,err=pcall(verify,0)
    local stopped=not gc("isrunning")
    if running then gc("restart") end
    assert(ok,err)
    assert(stopped)
    local _,early=query:each(function() return false end)
    assert(early.visited==2 and not early.bitmapBytes)
    local _,limited=ordered:take(390):toTable()
    assert(limited.visited>1024 and not limited.bitmapBytes)
    local _,budget=ordered:requireBounded(1201):toTable()
    assert(budget.visited==1200 and not budget.bitmapBytes)
    local _,custom=query:where(function() return true end):toTable()
    assert(custom.relatedProbes>1024 and not custom.bitmapBytes)
    local ok,err=pcall(function()
        query:each(function(row) if row.id>1100 then error("stop after map") end end)
    end)
    assert(not ok and tostring(err):find("stop after map",1,true))
    db:transaction(function()
        flags:update(1,{ok=false})
        flags:update(2,{ok=true})
    end)
    verify(1)
    local negative,neg=eligible:whereNot("account",flags:where("ok",true)):withStats():select("id"):toTable()
    assert(#negative==400 and negative[1]==2 and negative[#negative]==1198 and neg.bitmapRows==802)
end
db:close()
-- A protected adapter translates exact matches back to logical keys. On
-- a miss the adjacent physical key can lie on either side of the range.
if provider=="memory" then
    local miss,attempts=false,0
    local function open()
        local env=require("persist.providers.memory").open()
        function env:authority() return "test" end
        function env:authorize() return true end
        local begin=env.begin
        function env:begin(write)
            local tx=begin(self,write)
            local seek=tx.seek
            function tx:seek(key,reverse,strict)
                if miss then
                    attempts=attempts+1
                    return reverse and key or "", "unrelated"
                end
                return seek(self,key,reverse,strict)
            end
            return tx
        end
        return env
    end
    local scoped=persist.open(nil,{provider={open=open}})
    local people=scoped:_declareLegacy("people",{indexes={"phone"}})
    people:insert{id=1,phone="123"}
    local lookup=people:where("phone","123"):requireIndex():requireBounded(1):withStats()
    local recent=people:orderByDescending("phone"):requireBounded(1):withStats()
    assert(lookup:first().id==1 and recent:first().id==1)
    miss=true
    local function verifyMiss(query)
        local result,stats=query:take(1):toTable()
        assert(#result==0 and stats.visited==0 and stats.primaryFetches==0)
    end
    verifyMiss(lookup)
    verifyMiss(recent)
    scoped:transaction(function() verifyMiss(lookup) end)
    assert(attempts==3)
    scoped:close()
end
print("PQuery planner",provider,"ok")
