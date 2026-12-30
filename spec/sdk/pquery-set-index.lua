-- An integer group key and a boolean flag can prove both existence and
-- absence from one ordered index. Exercise duplicate and encoding boundaries.
if not arg[4] then package.cpath="./build/?.so;"..package.cpath end
local persist=require("persist")
local provider,path,layout,key=table.unpack(arg)
local opts={provider=provider,layout=layout}
if key then opts.compression,opts.encryption="lz4",{keyFile=key} end
local db=persist.open(path,opts)
local binary=layout=="binary"
local function create(name,slot,compact)
    local schema={indexes={"sender","body",
        {name="byFlag",fields={"sender","flag"},compact=compact},
        {name="byBody",fields={"body","flag"},compact=compact}}}
    if binary then
        schema.slot=slot
        schema.fields={{"sender","integer"},{"flag","boolean"},{"body","bytes"}}
    end
    return db:create(name,schema)
end
local function equal(got,want)
    assert(#got==#want,#got.." versus "..#want)
    for i,v in ipairs(want) do assert(got[i]==v,i) end
end
local function fails(code,fn)
    local ok,err=pcall(fn)
    assert(not ok and tostring(err):find(code,1,true),tostring(err))
    assert(not db.reading)
end
local keys={-2147483647-1,-1,0,1,63,64,255,256,4095,4096,65535,2147483647}
local function exercise(c)
    local all=c:distinct("sender")
    local yes=c:where("flag",true):distinct("sender")
    local no=c:where("flag",false):distinct("sender")
    local empty=all:except(yes)
    assert(empty:count()==0)
    assert(package.loaded["persist.query.sets"])
    assert(not package.loaded["persist.query.groups"] and not package.loaded["persist.query.aggregate"])
    local allowTrue,allowFalse,onlyTrue,onlyFalse={},{},{},{}
    db:transaction(function()
        local id=0
        local function insert(n,flag)
            id=id+1
            c:insert{id=id,sender=n,flag=flag,body=flag and "a" or "z"}
        end
        for i,n in ipairs(keys) do
            if i%3~=0 then
                allowFalse[#allowFalse+1]=n
                if i%3==1 then onlyFalse[#onlyFalse+1]=n end
                for _=1,7 do insert(n,false) end
            end
            if i%3~=1 then
                allowTrue[#allowTrue+1]=n
                if i%3==0 then onlyTrue[#onlyTrue+1]=n end
                for _=1,3 do insert(n,true) end
            end
        end
    end)
    equal(all:toTable(),keys)
    fails("PERSIST.NO_INDEX",function() c:requireIndex():distinct("sender"):toTable() end)
    equal(c:orderBy("sender"):requireIndex():distinct("sender"):toTable(),keys)
    equal(yes:toTable(),allowTrue)
    equal(no:toTable(),allowFalse)
    local result,stats=empty:withStats():toTable()
    equal(result,onlyFalse)
    equal(all:except(no):toTable(),onlyTrue)
    equal(yes:except(no):toTable(),onlyTrue)
    equal(all:except(no):union(empty):intersect(yes):toTable(),onlyTrue)
    local first,early=empty:withStats():take(1):toTable()
    equal(first,{onlyFalse[1]})
    assert(early.visited<stats.visited and early.returned==1)
    local none,zero=empty:withStats():take(0):toTable()
    assert(#none==0 and zero.visited==0 and zero.indexSeeks==0)
    local n,stop=empty:withStats():each(function(k)
        assert(k==onlyFalse[1])
        return false
    end)
    assert(n==1 and stop.visited==early.visited)
    fails("STOP",function() empty:each(function() error("STOP") end) end)
    fails("PERSIST.BUSY",function() empty:each(function() c:get(1) end) end)
    local plan=empty:explain()
    if binary then
        assert(plan.strategy=="keyExcept" and plan.index=="byFlag" and plan.covering)
        assert(stats.strategy==plan.strategy and stats.index==plan.index)
        assert(stats.primaryFetches==0 and stats.decodedBytes==0 and stats.indexOnly)
        assert(stats.visited<=2*#keys and stats.indexSeeks==stats.visited+1)
        assert(early.visited==2)
        local values,s=all:withStats():toTable()
        equal(values,keys)
        assert(s.strategy=="keyDistinct" and s.primaryFetches==0)
    else
        assert(not plan.covering and stats.primaryFetches>0 and stats.decodedBytes>0)
    end

    -- Preserve individual limits, callbacks, unrelated orderings and nested
    -- budgets. Count both sides even when a merge stops in a suspended reader.
    equal(all:take(1):except(yes):toTable(),{onlyFalse[1]})
    equal(all:except(yes:take(0)):toTable(),keys)
    equal(all:except(c:orderBy("sender"):where("flag",true):take(1):distinct("sender")):toTable(),
        {keys[1],table.unpack(keys,3)})
    equal(c:orderByDescending("sender"):take(2):distinct("sender"):except(yes):toTable(),{})
    local callback=all:except(c:where(function(r) return r.flag end):distinct("sender"))
    equal(callback:toTable(),onlyFalse)
    assert(not callback:explain().covering)
    local strings=c:distinct("body"):except(c:where("flag",true):distinct("body"))
    equal(strings:toTable(),{"z"})
    assert(not strings:explain().covering)
    fails("PERSIST.BUDGET",function() empty:requireBounded(1):first() end)
    fails("PERSIST.BUDGET",function() all:except(yes:requireBounded(1)):first() end)
    fails("PERSIST.BUDGET",function() empty:union(all):requireBounded(2):first() end)
    local bounded=all:union(all):take(1):requireBounded(2):withStats()
    local _,work=bounded:toTable()
    assert(work.visited==2 and work.primaryFetches==2 and work.decodedBytes>0)
    assert(not bounded:explain().left.covering and not work.indexSeeks and not work.indexOnly)
    local was=onlyFalse[1]
    c:update(1,{flag=true})
    assert(empty:first()==onlyFalse[2])
    c:update(1,{flag=false})
    assert(empty:first()==was)
end
local a=create("events",1,binary or nil)
exercise(a)
local b=create("other",2)
equal(a:distinct("sender"):except(b:where("flag",true):distinct("sender")):toTable(),keys)
if binary then exercise(b) end
db:close()
print("PASS ordered set index",provider,layout)
