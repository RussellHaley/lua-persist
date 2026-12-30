-- A covered timestamp can filter a row without storing its message body.
package.cpath="./build/?.so;"..package.cpath
local persist=require("persist")
local provider,path=table.unpack(arg)
local opts={provider=provider,layout="binary"}
if provider=="tree" then opts.tuner=require("persist.tuner").new({maxShapes=128}) end
local db=persist.open(path,opts)
-- The same compact index supports both a complete ordering without
-- predicates and an ID-only window over a two-field equality prefix.
do
    local inbox=db:create("inbox",{slot=5,fields={{"folder","integer"},{"flag","boolean"},{"stamp","integer"}},
        indexes={{name="byFolder",fields={"folder","flag","stamp"},compact=true}}})
    inbox:insert{id=1,folder=2,flag=true,stamp=0}
    inbox:insert{id=2,folder=1,flag=true,stamp=2}
    inbox:insert{id=3,folder=1,flag=false,stamp=4}
    inbox:insert{id=4,folder=1,flag=true,stamp=1}
    local all=inbox:orderBy("folder"):thenBy("flag"):thenBy("stamp"):select("id"):take(3):withStats()
    local plan=all:explain()
    assert(plan.index=="byFolder" and not plan.indexOnly)
    assert(package.loaded["persist.query.planner"] and not package.loaded["persist.query.executor"])
    local rows,stats=all:toTable()
    assert(table.concat(rows,",")=="3,4,2" and stats.primaryFetches==3)
    local exact=inbox:where("folder",1):where("flag",true):orderBy("stamp"):select("id"):take(2):withStats()
    local ids,s=exact:toTable()
    assert(table.concat(ids,",")=="4,2")
    if db.env.indexOnlyWindow then
        assert(exact:explain().indexOnly and s.primaryFetches==0)
    end
    assert(package.loaded["persist.query.executor"] and not package.loaded["persist.query.pagination"])
end
local contacts=db:create("contacts",{slot=1,fields={{"city","bytes"},{"ok","boolean"}},
    indexes={"city"},cover={city={"ok"}}})
local messages=db:create("messages",{slot=2,fields={{"ref","bytes"},{"time","integer"},
    {"unread","boolean"},{"body","bytes"}},indexes={"time"},cover={time={"ref","unread"}}})
local city="A\0B"
contacts:insert{id="1",city=city,ok=true}
contacts:insert{id=1,city="Other",ok=true}
contacts:insert{id="1\0a",city=city,ok=false}
for i,ref in ipairs{"1","missing","1\0a","1","missing","1"} do
    messages:insert{id=i,ref=ref,time=({-2147483647-1,-1,0,0,1,2147483647})[i],
        unread=i~=4,body="body"..i}
end
local function window()
    return messages:where("unread",true):where("ref",contacts:where("city",city))
        :between("time",-2147483647-1,2147483647):orderByDescending("time")
        :thenByDescending("id"):withStats()
end
local q=window()
local function check()
    local ids,stats=q:select("id"):toTable()
    assert(table.concat(ids,",")=="6,3,1" and stats.primaryFetches==0)
    local plan=q:explain()
    assert(plan.deferredPrimary and not plan.covering)
    if provider=="tree" or provider=="mapped" then
        assert(plan.related[1].membership=="city" and stats.membershipProbes==3)
    end
    local list,s=q:toTable()
    assert(s.primaryFetches==3 and list[1].body=="body6" and list[2].ref=="1\0a")
    local preview=q:select({"id","body"})
    local first=preview:page(1)
    assert(package.loaded["persist.query.pagination"])
    assert(first.next and first.stats.primaryFetches==1 and first.rows[1].body=="body6")
    local second=preview:after(first.next):page(1)
    assert(second.rows[1].body=="body3" and second.stats.primaryFetches==1)
    assert(preview:before(second.previous):page(1).rows[1].id==6)
    local page=preview:after(preview:page(1,{maxCandidates=1}).next):page(1,{maxCandidates=2})
    assert(#page.rows==0 and page.next and page.stats.primaryFetches==0)
    assert(preview:after(page.next):page(1,{maxCandidates=1}).rows[1].id==3)
    local bodies,b=q:select("body"):toTable()
    assert(table.concat(bodies,",")=="body6,body3,body1" and b.primaryFetches==3)
    -- This preview traverses the primary collection without a covering
    -- index. An absent related equality can prove the window empty.
    local absent=messages:where("id",contacts:where("city","Nowhere")):select({"id","body"}):withStats()
    local empty=absent:page(2)
    assert(#empty.rows==0 and not empty.next)
    if provider=="tree" or provider=="mapped" then
        assert(empty.stats.indexChecks==1 and empty.stats.visited==0)
    end
    local present=messages:where("id",contacts:where("city",city)):select("body"):withStats():page(2)
    assert(#present.rows==0)
    local matching=messages:where("id",contacts:where("city","Other")):select({"id","body"}):withStats():page(2)
    assert(#matching.rows==1 and matching.rows[1].id==1 and matching.rows[1].body=="body1")
    local bounded=absent:requireBounded(3):page(1,{maxCandidates=2})
    assert(bounded.stats.visited==2 and bounded.next)
    local visits=0
    local callback=messages:where(function() visits=visits+1 return true end)
        :where("id",contacts:where("city","Nowhere")):select("body")
    assert(#callback:toTable()==0 and visits==6)
    local withBody=q:whereNot("body","body1")
    assert(not withBody:explain().deferredPrimary and #withBody:toTable()==2)
    local calls=0
    local cb=q:where(function(row) calls=calls+1 return row.body=="body3" end)
    assert(not cb:explain().deferredPrimary and #cb:toTable()==1 and calls==3)
    assert(not q:select(function(row) return row.body end):explain().deferredPrimary)
    assert(messages:where("ref",contacts:where("city",city):where("ok",true)):count()==3)
    assert(messages:where("ref",contacts:where("city","Other")):count()==0)
    assert(messages:whereNot("ref",contacts:where("city",city)):count()==2)
    assert(messages:where("ref",contacts:where("city",string.rep("x",251))):count()==0)
    local edge=messages:between("time",-1,1,{includeHigh=false}):orderBy("time"):select("id"):toTable()
    assert(table.concat(edge,",")=="2,3,4")
end
check()
local ok,err=pcall(function()
    db:transaction(function()
        contacts:update("1",{city="Other"})
        messages:update(3,{unread=false})
        error("UNDO_WINDOW")
    end)
end)
assert(not ok and tostring(err):find("UNDO_WINDOW",1,true))
check()
messages:update(3,{body="edit"})
assert(q:select("body"):toTable()[2]=="edit")
contacts:update("1",{city="Other"})
assert(#q:toTable()==1)
messages:update(3,{unread=false})
assert(#q:toTable()==0)
messages:update(3,{unread=true,time=3})
if provider~="memory" then
    db:close()
    db=persist.open(path,opts)
    messages,contacts=db:collection("messages"),db:collection("contacts")
end
local result,metrics=window():toTable()
assert(#result==1 and result[1].body=="edit" and metrics.primaryFetches==1)

-- Long bounded pages build an indexed membership map a piece at a time.
-- Replayed tokens may advance the private build but must return the same rows.
if provider=="tree" then
    local people=db:create("people",{slot=3,fields={{"city","bytes"}},indexes={"city"}})
    local events=db:create("events",{slot=4,fields={{"person","integer"},{"time","integer"}},indexes={"time"}})
    for first=1,1600,25 do
        db:transaction(function()
            for i=first,first+24 do
                people:insert{id=i,city=i%2==0 and "yes" or "no"}
                -- The first 128 matching secondary IDs end at 256.
                -- Present 255..258 in the middle of a much later outer
                -- page, crossing the completed portion in both directions.
                local ref=(i>=1025 and i<=1028) and i-770 or i
                events:insert{id=i,person=ref,time=i}
            end
        end)
    end
    local function query(negative)
        local q=events:between("time",1,1600):orderBy("time"):select("id"):withStats()
        local related=people:where("city","yes")
        if negative then return q:whereNot("person",related) end
        return q:where("person",related)
    end
    local function walk(negative)
        local q=query(negative)
        local token,ids=nil,{}
        local built,used,branch=0,false,nil
        repeat
            local page=(token and q:after(token) or q):page(32,{maxCandidates=32})
            assert(page.stats.visited<=32)
            if page.stats.bitmapRows then
                assert(page.stats.bitmapRows<=128 and (page.stats.bitmapBytes or 0)<=4096)
                built=built+page.stats.bitmapRows

                if not branch then
                    assert(page.stats.bitmapRows==128 and page.stats.relatedProbes==30)
                    assert(page.stats.bitmapBytes and page.stats.bitmapBytes<=4096)
                end
                if token and not branch and page.next then
                    local replay=q:after(token):page(32,{maxCandidates=32})
                    assert(table.concat(replay.rows,",")==table.concat(page.rows,","))
                    branch=token
                end
            end
            if page.stats.visited>0 and page.stats.relatedProbes==0 then used=true end
            for _,id in ipairs(page.rows) do ids[#ids+1]=id end
            token=page.next
        until not token
        assert(#ids==800 and built>0 and used and branch)
        for i,id in ipairs(ids) do assert(id==2*i-(negative and 1 or 0)) end
        return branch
    end
    local old=walk(false)
    walk(true)
    local measured=0
    for _,item in ipairs(opts.tuner:snapshot().queries) do
        if item.collection=="events" and item.bitmapRows then
            assert(item.boundedPages==item.executions,"lost incremental page telemetry")
            assert(item.bitmapRows>=800 and item.bitmapBytes<=8192)
            measured=measured+1
        end
    end
    assert(measured==2)
    -- A text ID invalidates the integer-only proof even when its city
    -- does not match. The oversized and mixed domains use exact probes.
    for _,extra in ipairs({-100000,"text"}) do
        people:insert{id=extra,city="no"}
        local q=query(false)
        local token,n=nil,0
        repeat
            local p=(token and q:after(token) or q):page(64,{maxCandidates=128})
            assert(not p.stats.bitmapRows and not p.stats.bitmapBytes)
            n=n+#p.rows
            token=p.next
        until not token
        assert(n==800)
        people:delete(extra)
    end
    people:update(2,{city="no"})
    local ok,err=pcall(function() query(false):after(old):page(32,{maxCandidates=32}) end)
    assert(not ok and tostring(err):find("PERSIST.STALE",1,true))
    local changed=query(false):where("id",1)
    ok,err=pcall(function() changed:after(old):page(32,{maxCandidates=32}) end)
    assert(not ok and tostring(err):find("PERSIST.TOKEN",1,true))
end
db:close()
print("PQuery windows",provider,"ok")
