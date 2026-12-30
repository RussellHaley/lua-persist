local function csv(values)
    local fields={}
    for i,value in ipairs(values) do
        local field=tostring(value)
        fields[i]=field:find('[,"]') and '"'..field:gsub('"','""')..'"' or field
    end
    return table.concat(fields,",")
end

local function render(rows)
    local path=os.tmpname()
    local file=assert(io.open(path,"w"))
    for _,row in ipairs(rows) do assert(file:write(csv(row),"\r\n")) end
    assert(file:close())
    local output={}
    local mockedIO=setmetatable({write=function(...)
        for i=1,select("#",...) do output[#output+1]=select(i,...) end
        return true
    end},{__index=io})
    local env=setmetatable({io=mockedIO,arg={"--baseline=stock","--title=Accounts & invoices",path}},
        {__index=_G})
    local run=assert(loadfile("benchmarks/query-advisor-report.lua","t",env))
    local ok,err=pcall(run)
    assert(os.remove(path))
    return ok,ok and table.concat(output) or err
end

local columns={"group","trial","arm","armLabel","index","probeReads","visits","returned","timedReads",
    "cpuNs","wallNs","writeBytes","writeOps","catalog","catalogScope","catalogDetail","parity",
    "syncs","peakLuaBytes","wallP95Ns"}
local stockA={"ledger, active",1,"stock","Existing lookup","entry",3,12,6,3,9000,12000,100,8,
    "accepted","Reference catalog","","match",2,1000,9000}
local ok,html=render({
    {table.unpack(columns)},stockA,
    {"ledger, active",2,"stock","Existing lookup","entry",3,18,6,3,15000,18000,200,8,
        "accepted","Reference catalog","","match",2,1100,10000},
    {"ledger, active",1,"rewrite","New lookup","account",3,6,6,3,4500,6000,100,8,
        "accepted","Reference catalog","","match",2,800,4500},
    {"ledger, active",2,"rewrite","New lookup","account",3,6,6,3,9000,12000,260,8,
        "accepted","Reference catalog","","match",2,900,5500},
    {"ledger, active",1,"rejected","<script>","", "", "", "", "", "", "", "", "",
        "rejected","Target catalog",'Catalog "v2", unsupported',"","","",""},
    {"ledger, active",1,"different writes","Different write count","entry",3,12,6,3,9000,12000,999,9,
        "", "", "", "", "", "", ""},
    {"another workload",1,"rewrite","Unpaired","account",3,6,6,3,4500,6000,100,8,
        "accepted","Reference catalog","","match","","",""},
})
assert(ok,html)
local function has(s) assert(html:find(s,1,true),s) end
has("Accounts &amp; invoices")
has("<h2>ledger, active</h2>")
has("<td>2.25 µs</td><td title=\"2 trials with this measurement\">1.75 µs</td>")
has("<td title=\"2 trials with this measurement\">2.00 µs</td>")
has('<td>180 B</td><td title="2 trials with this measurement">30 B</td>')
has('<td>999 B</td><td>—</td>')
has("<td>100 B</td><td>—</td>")
has('<td>Rejected</td><td><small>Rejected · Target catalog · Catalog &quot;v2&quot;, unsupported</small></td>')
has("&lt;script&gt;")
assert(not html:find("<script>",1,true))
has("<th scope=\"col\">Peak Lua memory</th>")
has("<th scope=\"col\">Read wall p95</th>")
has("<td>850 B</td><td>5.00 µs</td>")
has("<td>Unchecked</td>")

ok,html=render({
    {"arm","trial","relatedProbes","relatedCacheHits","boundedPages","emptyContinuationPages","missingRelatedIndex"},
    {"stock",1,"","","","",1},
    {"compound",1,4,0,5,2,0},
})
assert(ok,html)
has('<th scope="col">Related probes</th>')
has('<th scope="col">Empty pages with continuation</th>')
has('<th scope="col">Missing related-index errors</th>')
has("<td>4</td><td>0</td><td>5</td><td>2</td><td>0</td>")

local duplicate={table.unpack(stockA)}
ok,html=render({columns,stockA,duplicate})
assert(not ok and html:find("Duplicate trial",1,true))
print("PASS reusable query advisor reports, paired deltas, compatibility and escaped CSV text")
