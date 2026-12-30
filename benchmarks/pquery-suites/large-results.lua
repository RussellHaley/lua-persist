local sim=type(measure)=="function"
local path,key,op
if sim then
    package.path=""
    for file in io.lines("/data/inventory") do
        local mod=file:sub(1,-5):gsub("/",".")
        if mod=="persist.init" then mod="persist" end
        package.preload[mod]=assert(loadfile("/data/"..file,"b"))
    end
    path,key="/data/store","/data/test.key"
    local f=assert(io.open("/data/op"))
    op=f:read("l")
    f:close()
else
    path,key,op=table.unpack(arg)
end
local db=require("persist").open(path,{provider="tree",layout="binary",compression="lz4",encryption={keyFile=key},cachePages=32,dirtyPages=32})
local m,c,a=db:collection("messages"),db:collection("contacts"),db:collection("accounts")
local q=m:where("unread",true):where("contactId",c:where("city","Common")):where("accountId",a:where("enabled",true)):withStats()
if op=="ordered" then q=q:orderByDescending("timestamp"):select("id") end
local function request(i)
    collectgarbage("collect")
    collectgarbage("collect")
    local before=db:cacheStats()
    local base=sim and measure(true) or memory_reset()
    local n,acc,rows,stats=0,0
    local function add(id)
        n=n+1
        acc=(acc*257+id)%7000001
    end
    if op=="ordered" then rows,stats=q:toTable()
    elseif op=="each" then
        rows={}
        _,stats=q:each(function(v) rows[#rows+1]=v.id end)
    else
        _,stats=q:each(function(v) add(v.id) end)
    end
    local peak
    if sim then peak=select(2,measure()) else peak=memory_peak() end
    if rows then for _,id in ipairs(rows) do add(id) end end
    assert(n==stats.returned)
    local after=db:cacheStats()
    assert(after.bytes==before.bytes and after.syncs==before.syncs)
    local work={i,n,acc,stats.visited,stats.relatedProbes,stats.bitmapRows or 0,stats.bitmapBytes or 0,
        after.reads-before.reads,stats.primaryFetches,after.nativePeak,base,peak}
    rows,stats=nil,nil
    collectgarbage("collect")
    collectgarbage("collect")
    work[#work+1]=sim and measure() or math.floor(collectgarbage("count")*1024)
    print("probe",table.concat(work,","))
end
request(1)
request(2)
db:close()
