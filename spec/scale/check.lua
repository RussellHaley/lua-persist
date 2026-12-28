-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local path,phase,key=arg[1],arg[2],arg[3]
local lab=not key and require("lab")
local opts={provider="tree",largeVolume=true,layout="binary",compression="lz4",
    encryption=key and {keyFile=key} or {keyRef=lab.issue(1)},mergeLeaves=true,trimBytes=512}
local function open()
    local d=p.open(path,opts)
    local c=declare(d,"data",{slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}})
    local lim=d:capabilities().limits
    assert(lim.largeVolume and lim.unitBytes==512 and lim.volumeBytes==3221225472.0)
    assert(d:capabilities().maintenance)
    return d,c
end
local function data(i)
    return ("record"..i):rep(85)
end
local function seed(c)
    for j=0,39 do c:insertMany(25,function(i,r)
        r.id=j*25+i r.stamp=r.id r.body=data(r.id)
    end) end
end
local function verify(c,changed)
    assert(c:count()==1000)
    for i=1,1000 do assert(c:get(i).body==(changed and i==1 and "updated" or data(i)),i) end
    local rows=c:orderByDescending("stamp"):take(100):toTable()
    for i,r in ipairs(rows) do assert(r.id==1001-i) end
end
if phase=="invalid" then
    assert(not p.tryOpen(path,{provider="tree",largeVolume=true}))
    local save=opts.encryption
    for _,v in ipairs({39936,3221225984,65537}) do
        opts.maxBytes=v
        assert(not p.tryOpen(path,opts))
    end
    opts.maxBytes=nil
    opts.encryption={keyRef=lab.issue(2)}
    assert(not p.tryOpen(path,opts))
    opts.encryption=save
    opts.largeVolume=false
    assert(not p.tryOpen(path,opts))
elseif phase=="damage" then
    local ok,d=p.tryOpen(path,opts)
    if ok then
        local c=declare(d,"data",{slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}})
        assert(not pcall(function() verify(c,false) c:update(1,{body="bad"}) end))
        d:close()
    end
elseif phase=="full" then
    opts.maxBytes=128*512
    local d,c=open()
    local done=0
    for i=1,500 do
        local ok,e=d:attempt(function() c:insert({id=i,body=data(i),stamp=i}) end)
        if not ok then assert(e.code=="CAPACITY" and e.reconcile) break end
        done=i
    end
    assert(done>0 and done<500)
    d:close()
    d,c=open()
    assert(c:count()==done and c:get(done).body==data(done) and not c:get(done+1))
    d:close()
else
    local d,c=open()
    if phase=="seed" or phase=="cycle" then seed(c) end
    if phase=="update" then c:update(1,{body="updated"})
    else verify(c,phase=="after") end
    if phase=="cycle" then
        local high=d:space().fileBytes
        for j=0,35 do
            d:transaction(function()
                for i=1,25 do c:delete(1001-i-j*25) end
            end)
        end
        for i=1,5 do c:update(1,{body="round"..i}) end
        assert(c:count()==100 and d:space().merges>0)
        local small=d:space()
        assert(small.trims>0 and small.fileBytes<high)
        d:close()
        d,c=open()
        assert(c:count()==100 and c:get(1).body=="round5")
        for j=4,39 do c:insertMany(25,function(i,r)
            r.id=j*25+i r.body=data(r.id) r.stamp=r.id
        end) end
        c:update(1,{body=data(1)})
        d:close()
        d,c=open()
        verify(c,false)
        print("sizes",high,small.fileBytes,d:space().fileBytes)
    end
    d:close()
end
print("PASS",phase)
