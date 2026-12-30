-- Explicit ID ordering can use an equality index's trailing primary key.
if not arg[4] then package.cpath="./build/?.so;"..package.cpath end
local persist=require("persist")
local provider,path,layout,key=table.unpack(arg)
local opts={provider=provider,layout=layout}
if key then opts.compression,opts.encryption="lz4",{keyFile=key} end
local db=persist.open(path,opts)
local binary=layout=="binary"
local schema={indexes={"bucket","flag",{name="byBucketFlag",fields={"bucket","flag"},compact=binary or nil}}}
if binary then
    schema.slot=1
    schema.fields={{"bucket","bytes"},{"flag","boolean"},{"note","bytes"}}
end
local c=db:create("entries",schema)

-- Compare IDs independently of the database encoding, including embedded
-- zeroes, prefix strings, high bytes and the signed integer boundaries.
local function less(a,b)
    if type(a)~=type(b) then return type(a)=="number" end
    if type(a)=="number" then return a<b end
    for i=1,math.min(#a,#b) do
        local x,y=a:byte(i),b:byte(i)
        if x~=y then return x<y end
    end
    return #a<#b
end
local ids={-2147483647-1,-65536,-256,-1,0,1,63,64,255,256,65535,2147483647,
    "","\0","\0\255","A","A\0","A\0B","A\255","\127","\128","\255","\255\0"}
for i=1,280 do ids[#ids+1]=1000+i end
for i=1,20 do ids[#ids+1]="A\0"..string.char(i) end
local data={}
-- Keep classic index writes inside the encrypted 32-page dirty limit.
for last=#ids,1,-25 do
    db:transaction(function()
        for i=last,math.max(1,last-24),-1 do
            local id=ids[i]
            local row={id=id,bucket=(i>=13 and i<=23 or type(id)=="string" and id:sub(1,2)=="A\0"
                or i%7==0) and "A\0B" or i%5==0 and "A\0C" or "other",
                flag=i%3==0,note=i%2==0 and "even" or "odd"}
            data[#data+1]=row
            c:insert(row)
        end
    end)
end
local function expected(pred,reverse)
    local out={}
    for _,row in ipairs(data) do if pred(row) then out[#out+1]=row.id end end
    table.sort(out,function(a,b) if reverse then return less(b,a) end return less(a,b) end)
    return out
end
local function equal(got,want)
    assert(#got==#want,("length %d versus %d"):format(#got,#want))
    for i,v in ipairs(want) do assert(got[i]==v,"ID at position "..i) end
end
local function first(want,n)
    local out={}
    for i=1,math.min(n,#want) do out[i]=want[i] end
    return out
end
local function verify(q,pred,reverse,optimized)
    local want=expected(pred,reverse)
    local ids,stats=q:select("id"):withStats():toTable()
    equal(ids,want)
    assert(stats.returned==#want and stats.visited>=#want)
    if optimized and binary and (provider=="tree" or provider=="mapped") then
        assert(q:explain().index=="bucket")
        assert(stats.visited==#want,("visited %d for %d matches"):format(stats.visited,#want))
    end
    equal(q:select("id"):take(3):toTable(),first(want,3))
    local pageQuery=q:select("id"):withStats()
    local token,all,previous=nil,{},nil
    repeat
        local page=(token and pageQuery:after(token) or pageQuery):page(4)
        for _,id in ipairs(page.rows) do all[#all+1]=id end
        if previous and page.previous then
            local back=pageQuery:before(page.previous):page(4)
            equal(back.rows,previous)
        end
        previous,token=page.rows,page.next
    until not token
    equal(all,want)
end
local match=function(r) return r.bucket=="A\0B" end
verify(c:where("bucket","A\0B"):orderBy("id"),match,false,true)
verify(c:orderByDescending("id"):where("bucket","A\0B"),match,true,true)
verify(c:where("bucket","missing"):orderBy("id"),function() return false end,false,true)

-- Bounds and prefixes constrain the ID suffix of an equality run.
local low,high="\0","A\0B"
local bounded=function(r) return match(r) and not less(r.id,low) and less(r.id,high) end
verify(c:where("bucket","A\0B"):between("id",low,high,{includeHigh=false}):orderBy("id"),bounded,false,true)
verify(c:where("bucket","A\0B"):between("id",low,high,{includeHigh=false}):orderByDescending("id"),bounded,true,true)
local prefix=function(r) return match(r) and type(r.id)=="string" and r.id:sub(1,2)=="A\0" end
verify(c:where("bucket","A\0B"):startsWith("id","A\0"):orderBy("id"),prefix,false,true)
verify(c:where("bucket","A\0B"):startsWith("id","A\0"):orderByDescending("id"),prefix,true,true)

-- Repeated and contradictory equalities, negative and non-indexed filters
-- retain their normal predicate semantics.
verify(c:where("bucket","A\0B"):where("bucket","A\0B"):orderBy("id"),match,false)
verify(c:where("bucket","A\0B"):where("bucket","other"):orderBy("id"),function() return false end,false)
verify(c:where("bucket","A\0B"):whereNot("flag",true):orderByDescending("id"),
    function(r) return match(r) and not r.flag end,true)
verify(c:where("bucket","A\0B"):where("note","even"):orderBy("id"),
    function(r) return match(r) and r.note=="even" end,false)
-- The compound prefix must continue to take precedence when it is usable.
local compound=c:where("bucket","A\0B"):where("flag",true):orderBy("id")
verify(compound,function(r) return match(r) and r.flag end,false)
if binary then assert(compound:explain().index=="byBucketFlag") end

-- Callbacks keep their evaluation order and budgets retain their errors.
local calls=0
local callback=c:where(function(r) calls=calls+1 return r.flag end)
    :where("bucket","A\0B"):orderBy("id")
assert(callback:explain().index=="id")
local got=callback:select("id"):toTable()
equal(got,expected(function(r) return match(r) and r.flag end,false))
assert(calls==#data)
local ok,err=pcall(function()
    c:where("bucket","A\0B"):orderBy("id"):requireBounded(1):select("id"):toTable()
end)
assert(not ok and tostring(err):find("PERSIST.BUDGET",1,true),tostring(err))
assert(not db.reading)
assert(c:where("bucket","A\0B"):orderBy("id"):requireBounded(1):explain().index=="id")
assert(c:where("bucket","A\0B"):whereNot("flag",true):orderBy("id"):explain().index=="id")
local exact=c:where("bucket","A\0B"):where("id","A\0"):orderBy("id")
assert(exact:explain().index=="id")
equal(exact:select("id"):toTable(),{"A\0"})
local oversized=c:where("bucket",string.rep("x",300)):orderBy("id"):select("id")
assert(#oversized:toTable()==0)
-- No compounds or options. Exercise the simple planner and compare it
-- with the statistics and page paths, which use the range planner.
local plain=db:create("simple",{indexes={"bucket","flag"},slot=binary and 2 or nil,fields=schema.fields})
for i=1,20 do plain:insert{id=i,bucket=i%5==0 and "hit" or "miss",flag=i%2==0,note="x"} end
local filter=plain:where("bucket","hit")
for _,q in ipairs({filter:orderBy("id"),filter:orderByDescending("id")}) do
    local p=q:explain()
    assert(p.index=="bucket" and p.equalityPrefix[1]=="bucket" and p.ordering[1]=="id" and p.residual==0)
    local expected=p.reverse and {20,15,10,5} or {5,10,15,20}
    equal(q:select("id"):toTable(),expected)
    local values,s=q:withStats():select("id"):toTable()
    equal(values,expected)
    assert(s.visited==4)
end
assert(plain:where("flag",true):orderBy("id"):explain().index=="id")
local boundedPage=filter:orderBy("id"):withStats():page(1,{maxCandidates=2})
assert(#boundedPage.rows==0 and boundedPage.next and boundedPage.stats.visited==2)
local long=string.rep("x",binary and 246 or 112)
local wide=filter:between("id","",long):orderBy("id"):select("id")
equal(wide:toTable(),{})
-- The compact binding shares its row decoder between bounded windows
-- and single equality lookups. Verify detached rows, the false scalar,
-- empty and short windows, and both ID representations.
local sorted=plain:orderBy("bucket"):take(25):toTable()
assert(#sorted==20 and sorted[1].id==5 and sorted[4].id==20 and sorted[5].id==1)
sorted[1].note="changed"
assert(filter:first().note=="x" and filter:select("flag"):first()==false)
assert(plain:where("bucket","absent"):first()==nil)
assert(#plain:orderBy("bucket"):take(0):toTable()==0)
local desc=plain:orderByDescending("bucket"):take(20):select("id"):toTable()
for i=1,20 do assert(desc[i]==sorted[21-i].id) end
local full=c:orderBy("bucket"):take(100):toTable()
local projected=c:orderBy("bucket"):take(100):select("id"):toTable()
assert(#full==100 and #projected==100)
for i,row in ipairs(full) do
    assert(row.id==projected[i] and row.note==c:get(row.id).note)
end
db:close()
print("PASS explicit ID ordering",provider,layout)
