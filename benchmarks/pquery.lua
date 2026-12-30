-- Exploratory host workload. Use a fresh tree path and disposable key.
-- Compare first screen results, including the same cap of 256 candidates.
local persist=require("persist")
local path,key=assert(arg[1]),assert(arg[2])
local opts={provider="tree",layout="binary",encryption={keyFile=key},
    compression="lz4",dirtyPages=32}
local db=persist.open(path,opts)
local contacts=db:create("contacts",{slot=1,fields={{"city","bytes"}}})
local messages=db:create("messages",{slot=2,indexes={"timestamp"},fields={
    {"timestamp","integer"},{"contactId","integer"},{"unread","boolean"},{"body","bytes"}}})
contacts:insertMany(1000,function(i,r)
    r.id=i
    r.city=i%23==0 and "Rare" or i%2==0 and "Common" or "Other"
end)
local body=string.rep("text",24)
for batch=0,99 do
    messages:insertMany(1000,function(i,r)
        local id=batch*1000+i
        r.id,r.timestamp,r.body=id,id//3,body
        r.contactId=id%17==0 and 1001 or 1+((id//4)*37)%1000
        r.unread=id%5~=0
    end)
end
db:close()
db=persist.open(path,opts)
contacts,messages=db:collection("contacts"),db:collection("messages")
local recent=messages:orderByDescending("timestamp")
local function batchRead(city)
    local rows,token={},nil
    for _=1,8 do
        local page=(token and recent:after(token) or recent):page(32)
        local ids,slots={},{}
        for _,row in ipairs(page.rows) do
            if row.unread and not slots[row.contactId] then
                ids[#ids+1]=row.contactId
                slots[row.contactId]=#ids
            end
        end
        local fetched=contacts:getMany(ids)
        for _,row in ipairs(page.rows) do
            local contact=row.unread and fetched[slots[row.contactId]].value
            if contact and contact.city==city then
                rows[#rows+1]=row
                if #rows==20 then return rows end
            end
        end
        token=page.next
        if not token then break end
    end
    return rows
end
local function ids(rows)
    local result={}
    for i,row in ipairs(rows) do result[i]=row.id end
    return table.concat(result,",")
end
print("city,method,rows,median_cpu_us,p95_cpu_us,visited,probes,hits")
for _,city in ipairs{"Common","Rare","Absent"} do
    local inbox=recent:where("unread",true):where("contactId",contacts:where("city",city)):withStats()
    local function query()
        local page=inbox:page(20,{maxCandidates=256})
        return page.rows,page.stats
    end
    local expected=ids(batchRead(city))
    local rows,stats=query()
    assert(ids(rows)==expected)
    local times={{},{}}
    local methods={batchRead,query}
    for i=1,101 do
        for j=1,2 do
            local k=1+(i+j)%2
            local start=os.clock()
            local result=methods[k](city)
            times[k][i]=(os.clock()-start)*1000000
            assert(ids(result)==expected)
        end
    end
    for k,t in ipairs(times) do
        table.sort(t)
        print(table.concat({city,k==1 and "getMany" or "PQuery",#rows,
            math.floor(t[51]),math.floor(t[96]),k==2 and stats.visited or "",
            k==2 and stats.relatedProbes or "",k==2 and stats.relatedCacheHits or ""},","))
    end
end
db:close()
