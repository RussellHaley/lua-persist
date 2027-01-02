local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local persist=require("persist")
local codec=require("persist.codec")
local provider,path,key=arg[1],arg[2],arg[3]
local opts={provider=provider,layout="binary"}
if key then opts.encryption={keyFile=key} opts.compression="lz4" end
local native=provider=="tree" or provider=="mapped"
local db=persist.open(path,opts)
local sender="sender\0\255"
local function fails(code,fn)
    local ok,err=pcall(fn)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
local function equal(a,b)
    assert(codec.encode(a)==codec.encode(b))
end
local function fixture(slot,dense)
    local c=db:create("messages"..slot,{slot=slot,
        fields={{"sender","bytes"},{"active","boolean"},{"stamp","integer"},{"label","bytes"},{"note","bytes","optional"}},
        indexes={"stamp",{name="inbox",fields={"sender","active","stamp"},compact=dense},
            {name="labels",fields={"stamp","label"},compact=dense}}})
    c:insertMany(80,function(i,r)
        r.id=i==9 and "id\0\255" or i
        r.sender=i%7==0 and sender.."more" or sender
        r.active=i%9~=0 or i==9
        r.stamp=(i//3)-7
        r.label=i%2==0 and "two\0" or "one\255"
    end)
    return c
end
local function verify(c)
    local window=db.env.compoundWindow
    local scalarWindow=db.env.window
    local lookup=db.env.lookup
    local calls,scalarCalls,lookups=0,0,0
    if native then
        assert(window and scalarWindow and lookup)
        function db.env:compoundWindow(...)
            calls=calls+1
            return window(self,...)
        end
        function db.env:window(...)
            scalarCalls=scalarCalls+1
            return scalarWindow(self,...)
        end
        function db.env:lookup(...)
            lookups=lookups+1
            return lookup(self,...)
        end
    end

    local query=c:where("sender",sender):where("active",true):orderByDescending("stamp")
    local plan=query:explain()
    assert(plan.index=="inbox" and plan.reverse and plan.residual==0)
    assert(plan.fusedFirst==native)
    local rows,stats=query:take(20):withStats():toTable()
    assert(#rows==20 and rows[1].id==80 and rows[2].id==79)
    assert(stats.visited==20 and stats.returned==20 and stats.primaryFetches==20 and stats.decodedBytes>0)
    assert(stats.physicalBytes==false)
    local all=query:take(128):select("id"):toTable()
    local stringID=false
    for _,id in ipairs(all) do if id=="id\0\255" then stringID=true end end
    assert(stringID and #all>20 and #all<80)
    -- The dense three-component key covers the two equality predicates,
    -- order and ID. Compare against the primary-reading implementation.
    local ids=query:select("id"):take(20):withStats()
    local only,onlyStats=ids:toTable()
    assert(only[1]==80 and only[2]==79 and onlyStats.visited==20)
    local capability=db.env.indexOnlyWindow
    local eligible=native and c.compounds[1].compact and capability
    assert(ids:explain().indexOnly==not not eligible)
    if eligible then
        assert(onlyStats.primaryFetches==0 and onlyStats.decodedBytes==0)
        db.env.indexOnlyWindow=false
        local ordinary,ordinaryStats=ids:toTable()
        equal(only,ordinary)
        assert(ordinaryStats.primaryFetches==20 and ordinaryStats.decodedBytes>0)
        db.env.indexOnlyWindow=capability
        local reordered=c:where("active",true):where("sender",sender)
            :orderByDescending("stamp"):select("id"):take(20):withStats()
        local reversed,reversedStats=reordered:toTable()
        equal(only,reversed)
        assert(reordered:explain().indexOnly and reversedStats.primaryFetches==0)
        assert(not query:select("id"):take(129):explain().indexOnly)
        fails("BUDGET",function() ids:requireBounded(1):toTable() end)
        local allIDs,allStats=query:select("id"):take(128):withStats():toTable()
        equal(allIDs,all)
        assert(allStats.primaryFetches==0)
        local ascending=c:where("sender",sender):where("active",true)
            :orderBy("stamp"):select("id"):take(128)
        local rev,ascStats=ascending:withStats():toTable()
        assert(ascStats.primaryFetches==0 and #rev==#all)
        for i,id in ipairs(rev) do assert(id==all[#all-i+1]) end
        local segment=query:between("stamp",-3,0,{includeHigh=false}):select("id"):take(20)
        local sliced,rangeStats=segment:withStats():toTable()
        assert(rangeStats.primaryFetches==0)
        db.env.indexOnlyWindow=false
        equal(sliced,segment:toTable())
        db.env.indexOnlyWindow=capability
        assert(not query:select("id"):explain().indexOnly)
        assert(not query:select("id"):take(0):explain().indexOnly)
        assert(not query:where("sender",sender):select("id"):take(1):explain().indexOnly)
        assert(not query:whereNot("label","missing"):select("id"):take(1):explain().indexOnly)
        assert(not query:select(function(r) return r.id end):take(1):explain().indexOnly)
        assert(not query:where(function() return true end):take(1):select("id"):explain().indexOnly)
        local protected=db.sensitiveGC
        db.sensitiveGC=true
        assert(not ids:explain().indexOnly)
        db.sensitiveGC=protected
    end
    assert(query:take(0):first()==nil)
    local bounded=query:between("stamp",-3,0,{includeHigh=false}):requireBounded(20):take(20)
    local fast,metrics=bounded:withStats():toTable()
    assert(#fast>0 and #fast<20)
    for _,row in ipairs(fast) do assert(row.stamp>=-3 and row.stamp<0) end
    local labels=c:where("stamp",0):startsWith("label","one"):take(20):select("id"):toTable()
    assert(#labels==2 and labels[1]==21 and labels[2]==23)
    local asc=c:where("sender",sender):where("active",true):orderBy("stamp"):take(20):toTable()
    assert(asc[1].id==1 and asc[2].id==2)
    fails("BUDGET",function() query:requireBounded(1):take(2):toTable() end)
    fails("NIL_RESULT",function() query:select("note"):first() end)

    local before=calls
    local residual=query:where("label","one\255"):take(5):toTable()
    assert(#residual==5 and calls==before)
    local projected=query:select({"id","note"}):first()
    assert(projected.id==80 and projected.note==nil and calls==before)
    assert(query:page(1).rows[1].id==80 and calls==before)
    local exposed=query:select("active"):take(1):toTable()
    assert(#exposed==1 and exposed[1])
    local unrelated=c:orderByDescending("stamp"):take(2):select("id"):toTable()
    assert(unrelated[1]==80 and unrelated[2]==79)
    -- The labels index gives two nonmatches followed by one match.
    local filtered=c:where("stamp",19):where("label","one\255"):orderByDescending("label")
    local ids=filtered:select("id"):take(1):withStats()
    assert(ids:explain().residual==1 and ids:explain().fusedFirst==native)
    before=calls
    local got,work=ids:requireBounded(3):toTable()
    assert(#got==1 and got[1]==79 and work.visited==3 and work.primaryFetches==3)
    assert(calls==before+(native and 1 or 0))
    fails("BUDGET",function() ids:requireBounded(2):toTable() end)
    fails("NIL_RESULT",function() filtered:select("note"):first() end)
    assert(filtered:select("label"):first()=="one\255")
    assert(filtered:select("stamp"):first()==19)
    assert(filtered:select("active"):first()==true)
    assert(c:where("stamp",-4):where("id","id\0\255"):orderBy("label"):select("id"):first()=="id\0\255")
    assert(c:where("active",false):where("stamp",-1):orderBy("label"):select("active"):first()==false)
    assert(c:where("stamp",19):where("note","missing"):orderBy("label"):select("note"):first()==nil)
    assert(c:where("stamp",19):where("label","two\0"):orderBy("label"):select("id"):first()==78)
    before=calls
    assert(filtered:select("id"):page(1).rows[1]==79)
    assert(filtered:select("id"):take(129):toTable()[1]==79)
    assert(filtered:select({"id"}):first().id==79)
    assert(filtered:select(function(r) return r.id end):first()==79)
    assert(filtered:where("active",true):select("id"):first()==79)
    assert(c:where("stamp",19):whereNot("label","two\0"):orderBy("label"):select("id"):first()==79)
    -- Historically these non-field keys find no matches in ordinary rows.
    for _,field in ipairs{true,123,{}} do
        assert(c:where("stamp",19):where(field,1):orderBy("label"):select("id"):first()==nil)
    end
    local seen=0
    local cb=c:where("stamp",19):where(function(r)
        seen=seen+1
        return r.id==79
    end):orderByDescending("label"):select("id")
    assert(cb:first()==79 and seen==3 and calls==before)
    if native then
        db.env.compoundWindow=nil
        local slow,counts=ids:requireBounded(3):toTable()
        equal(slow,got)
        equal(counts,work)
        db.env.compoundWindow=window
    end
    local exact=c:where("stamp",19)
    assert(exact:first().id==78 and exact:explain().fusedFirst==native)
    if native then
        assert(calls>=8 and scalarCalls==1 and lookups==1)
        db.env.compoundWindow=nil
        local portable,details=query:take(20):withStats():toTable()
        equal(rows,portable)
        equal(stats,details)
        portable,details=bounded:withStats():toTable()
        equal(fast,portable)
        equal(metrics,details)
        db.env.compoundWindow=window
        db.env.window=scalarWindow
        db.env.lookup=lookup
    end
end

local dense=fixture(1,true)
local plain=fixture(2,nil)
verify(dense)
verify(plain)
dense:update(80,{sender="different",stamp=30})
assert(dense:where("sender",sender):where("active",true):orderByDescending("stamp"):first().id==79)
assert(dense:where("sender","different"):where("active",true):orderByDescending("stamp"):first().id==80)
dense:update(80,{sender=sender,stamp=19})
if native then
    -- A reference that disagrees with the ID in the compound key must fail.
    local row=dense:get(80)
    local spec=dense.compounds[1]
    local indexKey=dense:_buildIndexEntry(spec.name,spec,spec.prefix,row,dense.prefix..dense.key(80))
    local tx=db.env:begin(true)
    tx:put(indexKey,dense.key(79))
    tx:commit()
    fails("STALE_INDEX",function()
        dense:where("sender",sender):where("active",true):orderByDescending("stamp"):first()
    end)
    fails("STALE_INDEX",function()
        dense:where("sender",sender):where("active",true):orderByDescending("stamp"):select("id"):take(1):toTable()
    end)
    tx=db.env:begin(true)
    tx:put(indexKey,"")
    local missingKey=dense.prefix..dense.key(80)
    local raw=tx:get(missingKey)
    tx:del(missingKey)
    tx:commit()
    fails("STALE_INDEX",function()
        dense:where("sender",sender):where("active",true):orderByDescending("stamp"):first()
    end)
    tx=db.env:begin(true)
    -- A malformed field on a rejected row must still fail validation.
    tx:put(missingKey,raw:sub(1,-2))
    tx:commit()
    fails("FORMAT",function()
        dense:where("stamp",19):where("label","one\255"):orderByDescending("label"):select("id"):first()
    end)
    tx=db.env:begin(true)
    tx:put(missingKey,raw)
    tx:commit()
end
db:close()
if provider~="memory" then
    db=persist.open(path,opts)
    verify(db:collection("messages1"))
    db:close()
end
print("PASS bounded compound windows and scalar reads",provider)
