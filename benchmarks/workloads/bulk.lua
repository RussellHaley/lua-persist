-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua"
package.cpath="./build/host/?.so"
local engine,path,scale=arg[1],arg[2],arg[3]
local encrypted=engine=="mbedtls" or engine=="aes"
if encrypted then
    local module=engine=="mbedtls" and "pool-mbedtls" or "pool"
    package.cpath="./build/host/"..module.."/?.so;"..package.cpath
end
local nc,nm,nj=1000,10000,1000
if scale=="large" then nc,nm,nj=10000,100000,100000 end
if scale=="small" then nc,nm,nj=100,1000,100 end
if scale=="million" then nm=1000000 end
local bodies={}
local fixture=assert(io.open(arg[5],"rb"))
for i=0,63 do bodies[i]=assert(fixture:read(96)) end
fixture:close()
local projected
local db,contacts,messages,jobs,counts,latest
local open,close,seed,get,phone,page,update,enqueue,react,verify,metrics
local sql
if engine=="lua" then
    local direct=require("direct")
    local run=direct.run
    sql=run
    local begin,commit,contact,message,job,push,head,ack,pop,find,lookup,recent,flag=0,1,2,3,4,5,6,7,8,9,10,11,12
    open=function(expect)
        direct.open(path)
        if expect then assert(run(17).n==expect) end
    end
    close=direct.close
    react=function()
        run(begin)
        local item=run(head)
        run(ack,item.id,item.n)
        run(pop,item.id)
        run(commit)
    end
    seed=function(kind,batch)
        run(begin)
        for id=(batch-1)*25+1,batch*25 do
            if kind=="contacts" then run(contact,id,1000000+id,"Person "..id)
            elseif kind=="messages" then run(message,id,id,id%nc,bodies[id%64])
            else run(job,id,id) end
        end
        if kind=="jobs" then run(push,batch*25,25) end
        run(commit)
        if kind=="jobs" then react() end
    end
    get=function(k) return run(find,k) end
    phone=function(k) return run(lookup,k) end
    page=function() return run(recent) end
    projected=function() return run(19) end
    update=function(k) run(begin) run(flag,k) run(commit) end
    enqueue=function(i)
        run(begin) run(job,nj+i,i) run(push,nj+i,1) run(commit)
    end
    metrics=function() usage(direct.heap(),0) end
    verify=function()
        assert(run(13).n==nc and run(14).n==nm and run(15).n==nj+50)
        local receipts=run(16)
        assert(receipts.n==nj//25+50 and receipts.total==nj+50 and run(18).n==100)
    end
else
    local persist=require("persist")
    local peakPages=0
    local tree=engine=="compact" or engine=="lz4" or encrypted
    local opts={provider=tree and "tree" or engine,journal=true,compactJournal=true,layout="binary"}
    if encrypted or engine=="lz4" then opts.compression="lz4" end
    if encrypted then opts.encryption={keyFile=arg[4]} end
    local bytes,workspace,native=0,0,0
    open=function(expect)
        db=persist.open(path,opts)
        if encrypted then
            local native=require("lp_native")
            assert(native.internalCacheLimit==32)
            if engine=="mbedtls" or native.hostKeyFileCrypto then
                assert(native.hostKeyFileCrypto==(engine=="mbedtls" and "mbedtls" or "openssl"))
            end
            assert(db:cacheStats().cacheLimit==32 and db:capabilities().limits.dirtyPages==34)
        end
        contacts=declare(db,"contacts",{slot=1,indexes={"phone"},fields={{"phone","integer"},{"name","bytes"}}})
        messages=declare(db,"messages",{slot=2,indexes={"stamp"},fields={{"stamp","integer"},{"peer","integer"},{"read","boolean"},{"body","bytes"}}})
        jobs=declare(db,"jobs",{slot=3,fields={{"source","integer"},{"kind","bytes"}}})
        counts=declare(db,"counts",{slot=4,fields={{"n","integer"}}})
        db:reaction("activity",{version=1,watch=jobs,writes={"counts"},run=function(e,t)
            t.counts:insert({id=e.items[#e.items].id,n=#e.items})
        end})
        if db.blocked then assert(db:resumeReactions()==expect) end
        latest=messages:orderByDescending("stamp"):take(20)
    end
    close=function()
        assert(#db.errors==0)
        if tree then
            local m=db.env:metrics()
            peakPages=math.max(peakPages,m.peakPages)
            workspace=math.max(workspace,m.workspace)
            bytes=bytes+m.bytes native=math.max(native,m.nativePeak)
        end
        if tree then assert(db:syncAndClose()) else db:close() end
    end
    react=function() assert(db:dispatch(1)==1 and not db.blocked) end
    seed=function(kind,batch)
        local collection=kind=="contacts" and contacts or kind=="messages" and messages or jobs
        collection:insertMany(25,function(i,row)
            local id=(batch-1)*25+i
            row.id=id
            if kind=="contacts" then row.phone=1000000+id row.name="Person "..id
            elseif kind=="messages" then
                row.stamp=id row.peer=id%nc row.body=bodies[id%64] row.read=false
            else row.source=id row.kind="refresh" end
        end)
        if kind=="jobs" then react() end
    end
    get=function(k) return messages:get(k) end
    phone=function(k) return contacts:where("phone",k):requireIndex():first() end
    page=function() return latest:toTable() end
    projected=function() return latest:select("peer"):toTable() end
    update=function(k) messages:update(k,{read=true}) end
    enqueue=function(i) jobs:insert({id=nj+i,source=i,kind="refresh"}) end
    metrics=function()
        if tree then print("TREE",workspace,bytes,native) end
        usage(engine=="sqlite" and db.env:metrics().sqliteHeap or 0,peakPages)
    end
    verify=function()
        assert(contacts:count()==nc and messages:count()==nm and jobs:count()==nj+50)
        local total=0
        counts:each(function(r) total=total+r.n end)
        assert(counts:count()==nj//25+50 and total==nj+50 and messages:where("read",true):count()==100)
    end
end
local function timed(name,n,fn)
    for i=1,n do
        local start=clock_ns()
        fn(i)
        record_time(i,clock_ns()-start)
    end
    finish_time(name,n)
end
local function check(r,k)
    assert(r.id==k and r.stamp==k and r.peer==k%nc and r.read==false and r.body==bodies[k%64])
end
open()
for _,case in ipairs({{"contacts",nc},{"messages",nm},{"jobs",nj}}) do
    timed(case[1],case[2]//25,function(i) seed(case[1],i) end)
end
close()
open(0)
timed("get",500,function(i)
    local k=1+i*7919%nm
    check(get(k),k)
end)
timed("phone",300,function(i)
    local k=1+i*89%nc
    local r=phone(k+1000000)
    assert(r.id==k and r.phone==k+1000000 and r.name=="Person "..k)
end)
timed("latest20",100,function()
    local rows=page()
    assert(#rows==20)
    for j=1,20 do check(rows[j],nm-j+1) end
end)
timed("peers20",100,function()
    local rows=projected()
    assert(#rows==20)
    for j=1,20 do assert(rows[j]==(nm-j+1)%nc) end
end)
local state=73421
timed("random",4000,function()
    state=(state*1664525+1013904223)&0xffffffff
    local k=1+((state*nm)>>32)
    check(get(k),k)
end)
for _,count in ipairs({100,1000}) do
    for mode=0,1 do
        local rng,keys=8913,{}
        local n=count==100 and 40 or 10
        for r=1,n do
            for i=1,count do
                rng=(rng*1664525+1013904223)&0xffffffff
                keys[i]=count==100 and 1+((rng*nm)>>32) or i
            end
            local start=clock_ns()
            if mode==0 then
                for i=1,count do check(get(keys[i]),keys[i]) end
            else
                for first=1,count,250 do
                    local last=math.min(count,first+249)
                    if sql then
                        sql(21)
                        for i=first,last do check(get(keys[i]),keys[i]) end
                        sql(1)
                    else
                        local ids=count<=250 and keys or {table.unpack(keys,first,last)}
                        local rows=messages:getMany(ids)
                        assert(#rows==#ids)
                        for i,k in ipairs(ids) do assert(rows[i].found and rows[i].id==k) check(rows[i].value,k) end
                    end
                end
            end
            record_time(r,clock_ns()-start)
        end
        finish_time(count==100 and (mode==0 and "random100" or "many100") or
            (mode==0 and "seq1000" or "many1000"),n)
    end
end
timed("update",100,function(i) update(1+i*97%nm) end)
timed("enqueue",50,enqueue)
close()
open(50)
timed("react",50,react)
close()
open(0)
local function crud(count,batch,reps,label)
    local ids={}
    for phase,name in ipairs({"create","edit","delete"}) do
        for r=1,reps do
            for j=0,count-1 do ids[j+1]=nm+1+(r-1)*count+(count==100 and (j*37+17)%100 or j) end
            local start=clock_ns()
            for first=1,count,batch do
                local function write()
                    for i=first,first+batch-1 do
                        local k=ids[i]
                        if phase==1 then
                            if sql then sql(3,k,k,k%nc,bodies[k%64])
                            else messages:insert({id=k,stamp=k,peer=k%nc,read=false,body=bodies[k%64]}) end
                        elseif phase==2 then
                            if sql then sql(12,k) else messages:update(k,{read=true}) end
                        else
                            if sql then sql(20,k) else messages:delete(k) end
                        end
                    end
                end
                if sql then sql(0) write() sql(1) else db:transaction(write) end
            end
            record_time(r,clock_ns()-start)
        end
        finish_time(name..label,reps)
        close()
        open(0)
        assert((sql and sql(14).n or messages:count())==nm+(phase==3 and 0 or count*reps))
        for k=nm+1,nm+reps*count do
            local row=get(k)
            if phase==3 then assert(row==nil)
            else assert(row.id==k and row.stamp==k and row.peer==k%nc and row.body==bodies[k%64] and row.read==(phase==2)) end
        end
    end
end
crud(1,1,100,"1")
crud(20,20,10,"20")
crud(100,25,3,"100")
crud(100,1,3,"100serial")
crud(1000,25,1,"1000")
metrics()
verify()
close()
print("PASS")
