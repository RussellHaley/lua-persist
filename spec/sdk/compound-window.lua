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
