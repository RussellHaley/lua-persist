-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local p=require("persist")
local mode,path=arg[1],arg[2]
local opts={provider=mode,trimBytes=1,compression=arg[3]}
if arg[4] then opts.encryption={keyFile=arg[4]} end
local function exercise(merge,long)
    opts.mergeLeaves=merge
    local file=path..tostring(merge)..tostring(long)
    local d,c
    local function open()
        if d then d:close() end
        d=p.open(file,opts)
        c=declare(d,"m",{indexes={"rank"}})
    end
    open()
    local function key(i)
        return long and string.rep("a",85)..string.format("%04d",i) or i
    end
    local function fill(i,r)
        r.id,r.rank,r.body=key(i),i,string.rep(string.char(64+i%26),620)
    end
    local count=long and 360 or 80
    for start=0,count-1,20 do
        c:insertMany(20,function(i,r) fill(i+start,r) end)
    end
    local function remove()
        for start=0,count-1,20 do
            d:transaction(function()
                for j=start+1,start+20 do if j%10~=0 then c:delete(key(j)) end end
            end)
        end
    end
    assert(not pcall(d.transaction,d,function()
        for i=1,18 do c:delete(key(i)) end
        error("rollback")
    end))
    assert(c:count()==count and d:space().merges==0)
    remove()
    assert((d:space().merges>0)==merge)
    assert(not pcall(d.compactStep,d,0) and not pcall(d.compactStep,d,33))
    d:transaction(function() assert(not pcall(d.compactStep,d)) end)
    d:compactStep(1)
    c:update(key(10),{rank=-1})
    local rev=d.revision
    local steps=0
    repeat
        steps=steps+1
        assert(steps<count*2)
    until d:compactStep(3)
    local bytes=d.env:metrics().bytes
    assert(d:compactStep() and bytes==d.env:metrics().bytes)
    assert(d.revision==rev and d:space().trimErrors==0)
    open()
    assert(c:count()==count//10 and d.revision==rev)
    for i=1,count do
        local r=c:get(key(i))
        if i%10==0 then
            assert(r.body==string.rep(string.char(64+i%26),620))
            assert(c:where("rank",i==10 and -1 or i):first().id==key(i))
        else assert(not r) end
    end
    for start=0,count-1,20 do
        d:transaction(function()
            for j=start+1,start+20 do
                if j%10~=0 then local r={} fill(j,r) c:insert(r) end
            end
        end)
    end
    open()
    assert(c:count()==count)
    d:close()
end
for _,m in ipairs({false,true}) do
    exercise(m,false)
    if root=="./" then exercise(m,true) end
end
print("PASS reclaim",mode,arg[3] or "classic")
