-- Match counted runs against a plain Lua table, including compact boundaries.
if not arg[4] then package.cpath="./build/?.so;"..package.cpath end
local p=require("persist")
local provider,path,layout,key=table.unpack(arg)
local opts={provider=provider,layout=layout}
if key then opts.compression,opts.encryption="lz4",{keyFile=key} end
local db=p.open(path,opts)
local binary=layout=="binary"
local tree=provider=="tree" or provider=="mapped"
local function fails(code,fn)
    local ok,why=pcall(fn)
    assert(not ok and tostring(why):find("PERSIST."..code,1,true),tostring(why))
    assert(not db.reading)
end
local function create(slot,compact)
    local schema={indexes={"owner","label",{name="byFlag",fields={"owner","flag"},compact=compact}}}
    if binary then
        schema.slot=slot
        schema.fields={{"owner","integer"},{"flag","boolean"},{"label","bytes"}}
    end
    return db:create("inbox"..slot,schema)
end
local ids={-2147483647-1,-90000,-1,0,1,63,64,255,256,4095,4096,65535,65536,2147483647}
for slot=1,binary and 2 or 1 do
    local c=create(slot,binary and slot==1 or nil)
    local expected={[true]={},[false]={},all={}}
    local function record(id,owner,flag)
        c:insert{id=id,owner=owner,flag=flag,label="owner"..owner}
        for _,which in ipairs({flag,"all"}) do
            local t=expected[which]
            t[owner]=(t[owner] or 0)+1
        end
    end
    local empty,stats=c:where("flag",true):withStats():eachCountBy("owner",function() error("EMPTY") end)
    assert(empty==0 and stats.visited==0)
    assert(package.loaded["persist.query.groups"])
    assert(not package.loaded["persist.query.aggregate"] and not package.loaded["persist.query.sets"])
    -- Wide and narrow IDs interleave with long, one-sided and mixed runs.
    for i,owner in ipairs(ids) do
        db:transaction(function()
            local n=i==1 and 2 or i==2 and 65 or i==3 and 80 or i==4 and 47 or 3
            for j=1,n do
                local id=i*1000+j
                record(j%3==0 and "k\0"..id or id,owner,i==4 or (i~=3 and j%2==0))
            end
        end)
    end
    local saved=c:where("flag",true):orderBy("owner"):withStats()
    local function verify(query,which)
        local prev,groups,total=nil,0,0
        local visited={}
        local n,s=query:withStats():eachCountBy("owner",function(k,count)
            assert(not prev or prev<k)
            assert(expected[which][k]==count)
            prev,visited[k],total,groups=k,true,total+count,groups+1
        end)
        assert(n==groups and n==s.groups and s.streaming and s.returned==total)
        local map,t=query:withStats():countBy("owner")
        for _,k in ipairs(ids) do
            assert(map[k]==expected[which][k])
            assert((visited[k]~=nil)==(map[k]~=nil))
        end
        if binary then
            for _,m in ipairs({s,t}) do
                assert(m.indexOnly and m.primaryFetches==0 and m.decodedBytes==0)
                assert(m.index==(which=="all" and "owner" or "byFlag"))
                assert(m.visited>=total)
            end
            if tree then
                assert(t.indexSeeks==1)
                if which=="all" then assert(s.indexSeeks==1)
                else assert(s.indexSeeks>1 and s.visited<t.visited) end
            end
        else assert(not s.indexOnly and s.primaryFetches>0) end
    end
    verify(saved,true)
    verify(c:where("flag",false),false)
    verify(c,"all")
    local n,s=saved:eachCountBy("owner",function(v,n)
        assert(v==ids[1] and n==1)
        return false
    end)
    assert(n==1 and s.visited<=4)
    -- An implicit group order cannot turn an unindexed input into a
    -- permitted one. In particular, do not borrow the byFlag route.
    for _,q in ipairs({c:requireIndex(),c:where("flag",true):requireIndex()}) do
        fails("NO_INDEX",function() q:countBy("owner") end)
        fails("NO_INDEX",function() q:eachCountBy("owner",function() error("UNEXPECTED_GROUP") end) end)
    end
    local indexed=c:where("owner",ids[1]):requireIndex()
    assert(indexed:countBy("owner")[ids[1]]==2)
    assert(indexed:eachCountBy("owner",function(k,n) assert(k==ids[1] and n==2) end)==1)
    verify(saved:requireIndex(),true)
    fails("BUDGET",function() saved:requireBounded(1):eachCountBy("owner",function() end) end)
    fails("BUSY",function() saved:eachCountBy("owner",function() c:get(1001) end) end)
    local calls=0
    local q=c:where(function(row) calls=calls+1 return row.flag end):withStats()
    local counts,slow=q:countBy("owner")
    assert(calls==c:count() and counts[ids[2]]==32 and not slow.indexOnly)
    local one=c:orderBy("owner"):take(1):countBy("owner")
    assert(one[ids[1]]==1 and not one[ids[2]])
    assert(c:orderBy("owner"):whereNot("flag",true):countBy("owner")[ids[3]]==80)
    assert(c:orderBy("owner"):between("owner",63,64):countBy("owner")[63]==3)
    assert(c:orderBy("label"):countBy("label").owner0==47)
    fails("PROJECTION",function() saved:select("owner"):eachCountBy("owner",function() end) end)
    if binary and provider=="tree" and not key then
        local index=require("persist.index")
        local before=c.compounds[1].prefix
        index.start(db,c.name,"byFlag",{mode="direct"})
        repeat local state=index.step(db,{rows=20}) until state.done
        assert(c.compounds[1].prefix~=before)
        verify(saved,true)
    end
end
db:close()
print("PASS indexed group counts",provider,layout)
