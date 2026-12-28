-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local p=require("persist")
local lab=require("lab")
local path,mode,n=arg[1],arg[2],tonumber(arg[3])
local function open(file,key,legacy,large)
    local d=p.open(file,{provider="tree",compression="lz4",layout="binary",
        legacySource=legacy,largeVolume=large,encryption={keyRef=lab.issue(key)}})
    return d,declare(d,"items",{slot=1,indexes={"rank"},fields={{"rank","integer"},{"text","bytes"}}})
end
local function body(id) return ("patient-free fixture "..id.." "):rep(8) end
local function seed(c)
    for i=0,n-1,25 do
        c:insertMany(25,function(j,r) r.id=i+j r.rank=i+j r.text=body(i+j) end)
    end
end
local function verify(c,sparse)
    assert(c:count()==(sparse and n//10 or n))
    c:orderBy("rank"):each(function(row)
        assert(row.rank==row.id and row.text==body(row.id) and (not sparse or row.id%10==0))
    end)
end
if mode=="seed" or mode=="oldwide" then
    local a,c=open(path,1,nil,mode=="oldwide")
    seed(c)
    a:close()
elseif mode=="readwide" then
    local a,c=open(path,1)
    verify(c)
    c:update(1,{text="new"})
    a:close()
    a,c=open(path,1)
    assert(c:get(1).text=="new")
    a:close()
elseif mode=="migrate" or mode=="resume" then
    assert(not pcall(open,path,1))
    local a,c=open(path,1,true)
    assert(not pcall(c.delete,c,1) and not pcall(a.compactStep,a))
    local b,d=open(path..".new",2)
    local copy=require("persist.upgrade")
    local function links(_,row) return row.id==row.rank end
    assert(not pcall(copy,a,b,{"missing"},"fixture",25,links))
    local start=clock_ns()
    local done,total
    for i=1,n//25+1 do
        done,total=copy(a,b,{"items"},"fixture",25,links)
        if done then break end
        if mode=="resume" and i==3 then
            a:close() b:close()
            a,c=open(path,1,true)
            b,d=open(path..".new",2)
            assert(not pcall(copy,a,b,{"items"},"changed",25,links))
        end
    end
    assert(done and total==n)
    print("COPY",clock_ns()-start,a:space().fileBytes,b:space().fileBytes,
        a:cacheStats().nativePeak+b:cacheStats().nativePeak)
    usage(0,0)
    a:close() b:close()
    b,d=open(path..".new",2)
    verify(d)
    b:close()
else
    local a,c=open(path,1)
    if mode=="fragment" then
        seed(c)
        for i=0,n-1,25 do
            a:transaction(function()
                for j=i+1,i+25 do if j%10~=0 then c:delete(j) end end
            end)
        end
    elseif mode=="compact" then
        local bytes=a:space().fileBytes
        local start=clock_ns()
        local count=0
        repeat
            count=count+1
            assert(count<=n)
        until a:compactStep(8)
        local elapsed=clock_ns()-start
        local stats=a:cacheStats()
        print("IDLE",elapsed,bytes,a:space().fileBytes,stats.nativePeak,stats.bytes,count)
        usage(0,0)
        assert(a:compactStep(8) and a:cacheStats().bytes==stats.bytes)
    end
    verify(c,true)
    a:close()
end
print("PASS")
