-- Render matched replay CSVs as one self-contained HTML report.
local config={title="LuaPersist query advisor report",baseline="current"}
local paths={}
for _,argument in ipairs(arg) do
    if argument=="--help" then
        print("Usage: lua benchmarks/query-advisor-report.lua [--title=TEXT] [--context=TEXT]"
            .." [--baseline=ARM] [--decision=TEXT] [--notes=TEXT] replay.csv [...] > report.html")
        return
    end
    local name,value=argument:match("^%-%-([%a]+)=(.*)$")
    if name then
        assert(({title=true,context=true,baseline=true,decision=true,notes=true})[name],
            "Unknown report option: "..name)
        config[name]=value
    else
        assert(argument:sub(1,2)~="--","Use --name=value for report options")
        paths[#paths+1]=argument
    end
end
assert(#paths>0,"Supply replay CSV files or use --help")
assert(config.baseline~="","Supply a nonempty baseline arm")

local function csv(line)
    local fields,pos={},1
    line=line:gsub("\r$","")
    while true do
        local value
        if line:sub(pos,pos)=='"' then
            local parts={}
            while true do
                local ending=assert(line:find('"',pos+1,true),"Unclosed CSV quote")
                parts[#parts+1]=line:sub(pos+1,ending-1)
                pos=ending+1
                if line:sub(pos,pos)~='"' then break end
                parts[#parts+1]='"'
            end
            value=table.concat(parts)
        else
            local ending=line:find(",",pos,true) or #line+1
            value=line:sub(pos,ending-1)
            assert(not value:find('"',1,true),"Unexpected CSV quote")
            pos=ending
        end
        fields[#fields+1]=value
        if pos>#line then return fields end
        assert(line:sub(pos,pos)==",","Expected CSV separator")
        pos=pos+1
    end
end

local byteCohorts={
    {"Inserts","insertBytes"},{"Deletes","deleteBytes"},
    {"Indexed-key edits","rekeyBytes"},{"Unrelated edits","unrelatedBytes"},
}
local extras={
    {"Build writes","buildBytes","bytes"},{"Write syncs","syncs"},
    {"Peak Lua memory","peakLuaBytes","bytes"},{"Peak native memory","peakNativeBytes","bytes"},
    {"Read CPU p95","cpuP95Ns","time"},{"Read wall p95","wallP95Ns","time"},
    {"Related probes","relatedProbes"},{"Related cache hits","relatedCacheHits"},
    {"Related bitmap rows","bitmapRows"},{"Related bitmap bytes","bitmapBytes","bytes"},
    {"Bounded pages","boundedPages"},{"Empty pages with continuation","emptyContinuationPages"},
    {"Missing related-index errors","missingRelatedIndex"},
}
local numbers={"probeReads","visits","returned","timedReads","cpuNs","wallNs","writeOps","writeBytes"}
for _,columns in ipairs({byteCohorts,extras}) do
    for _,column in ipairs(columns) do numbers[#numbers+1]=column[2] end
end
local catalog={accepted="Accepted",rejected="Rejected",unchecked="Unchecked"}
local parity={match="Match",mismatch="Mismatch",unchecked="Unchecked"}

local function orderedKey(list,lookup,key)
    if not lookup[key] then
        lookup[key]={name=key}
        list[#list+1]=lookup[key]
    end
    return lookup[key]
end

local groups,byGroup={},{}
for _,path in ipairs(paths) do
    local input=assert(io.open(path,"r"))
    local names=csv(assert(input:read("l"),"Empty replay CSV"):gsub("^\239\187\191",""))
    local seen={}
    for _,name in ipairs(names) do
        assert(name~="" and not seen[name],"Invalid or duplicate CSV column: "..name)
        seen[name]=true
    end
    for line in input:lines() do
        if line:match("%S") then
            local values=csv(line)
            assert(#values==#names,"Replay CSV row has the wrong number of columns")
            local row={}
            for i,name in ipairs(names) do
                if values[i]~="" then row[name]=values[i] end
            end
            assert(row.arm and row.trial,"Each CSV row needs an arm and trial")
            assert(catalog[row.catalog or "unchecked"] and parity[row.parity or "unchecked"],
                "Unsupported catalog or parity status")
            for _,name in ipairs(numbers) do
                if row[name] then
                    local n=tonumber(row[name])
                    assert(n and n>=0 and n<math.huge,"Invalid measurement: "..name)
                    row[name]=n
                end
            end
            local group=orderedKey(groups,byGroup,row.group or row.crypto or "Replay")
            if not group.arms then group.arms,group.byArm={},{} end
            local arm=orderedKey(group.arms,group.byArm,row.arm)
            if not arm.rows then arm.rows,arm.byTrial={},{} end
            assert(not arm.byTrial[row.trial],"Duplicate trial for "..group.name.."/"..arm.name)
            if row.armLabel then
                assert(not arm.label or row.armLabel==arm.label,"Conflicting arm labels")
                arm.label=row.armLabel
            end
            arm.rows[#arm.rows+1],arm.byTrial[row.trial]=row,row
        end
    end
    assert(input:close())
end
assert(#groups>0,"The report needs at least one replay row")

local function escape(value)
    return (tostring(value):gsub("[&<>\"']",{
        ["&"]="&amp;",["<"]="&lt;",[">"]="&gt;",['"']="&quot;",["'"]="&#39;",
    }))
end
local function write(...) assert(io.write(...)) end
local function format(n,unit)
    if n==nil then return "—" end
    if unit=="time" then return ("%.2f µs"):format(n/1000) end
    if unit=="bytes" then return (n%1==0 and "%.0f B" or "%.2f B"):format(n) end
    return (("%.2f"):format(n):gsub("0+$",""):gsub("%.$",""))
end
local function median(values)
    if #values==0 then return end
    table.sort(values)
    local half=#values//2
    if #values%2==1 then return values[half+1] end
    return values[half]/2+values[half+1]/2
end
local function summarize(arm,metric)
    local values={}
    for _,row in ipairs(arm.rows) do
        local n=metric(row)
        if n~=nil then values[#values+1]=n end
    end
    return median(values),#values
end
local function cell(n,unit,count)
    if n~=nil and count then
        write(('<td title="%d trials with this measurement">%s</td>'):format(count,format(n,unit)))
    else write("<td>",format(n,unit),"</td>") end
end
local function mean(total,n)
    if total and n and n>0 then return total/n end
end
local function visits(row) return mean(row.visits,row.probeReads) end
local function returned(row) return mean(row.returned,row.probeReads) end
local function cpu(row) return mean(row.cpuNs,row.timedReads) end
local function wall(row) return mean(row.wallNs,row.timedReads) end
local function bytes(row)
    if row.writeBytes then return row.writeBytes end
    local total=0.0
    for _,cohort in ipairs(byteCohorts) do
        local n=row[cohort[2]]
        if n==nil then return end
        total=total+n
    end
    return total
end
local function delta(baseline,metric,direction,matchWrites)
    return function(row)
        local paired=baseline and baseline.byTrial[row.trial]
        if not paired or (matchWrites and row.writeOps~=paired.writeOps) then return end
        local before,after=metric(paired),metric(row)
        if before~=nil and after~=nil then return direction*(after-before) end
    end
end
local function unique(arm,field,default)
    local values,seen={},{}
    for _,row in ipairs(arm.rows) do
        local value=row[field] or default
        if value and not seen[value] then values[#values+1],seen[value]=value,true end
    end
    return values
end
local function showStatus(arm,field,labels)
    local values=unique(arm,field,"unchecked")
    if #values==1 then return labels[values[1]] end
    local statuses={}
    for i,value in ipairs(values) do statuses[i]=labels[value] end
    return "Mixed ("..table.concat(statuses,", ")..")"
end
local function catalogEvidence(arm)
    local values,seen={},{}
    for _,row in ipairs(arm.rows) do
        if row.catalogScope or row.catalogDetail then
            local parts={catalog[row.catalog or "unchecked"]}
            if row.catalogScope then parts[#parts+1]=row.catalogScope end
            if row.catalogDetail then parts[#parts+1]=row.catalogDetail end
            local value=table.concat(parts," · ")
            if not seen[value] then values[#values+1],seen[value]=value,true end
        end
    end
    return values
end
local function rowLabel(arm) return escape(arm.label or arm.name) end

write([=[<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>]=],escape(config.title),[=[</title>
<style>
:root { color-scheme: light; --ink: #152d35; --muted: #466169; --line: #d4e0e3; --accent: #006753; }
* { box-sizing: border-box; }
body { margin: 0; background: #f6f9fa; color: var(--ink); font: 16px/1.5 system-ui, sans-serif; }
main { max-width: 1100px; margin: auto; padding: clamp(22px, 5vw, 60px) clamp(14px, 4vw, 44px); }
h1, h2, h3 { line-height: 1.2; letter-spacing: -.025em; margin: 0; }
h1 { font-size: clamp(28px, 5vw, 44px); }
h2 { font-size: 24px; }
h3 { font-size: 17px; margin-top: 20px; }
p { margin: .65rem 0 0; }
.note, header p, small { color: var(--muted); }
section, details { margin-top: 22px; padding: clamp(14px, 3vw, 24px); background: white; border: 1px solid var(--line); border-radius: 12px; }
.decision { background: #eaf7f1; border-color: #b9dace; }
.decision h2 { color: var(--accent); }
.scroll { overflow: auto; margin-top: 8px; }
table { width: 100%; border-collapse: collapse; white-space: nowrap; font-variant-numeric: tabular-nums; }
th, td { padding: 9px 12px; text-align: right; border-bottom: 1px solid var(--line); }
tr > :first-child { text-align: left; }
thead { background: #edf4f5; }
tr.base, .track { background: #eff5f6; }
.bars { display: grid; gap: 9px; margin-top: 12px; }
.bar { display: grid; grid-template-columns: minmax(116px, 1.2fr) 2.4fr minmax(46px, auto); gap: 8px; align-items: center; }
.bar strong { text-align: right; }
.track { height: 12px; border-radius: 8px; }
.fill { display: block; height: 100%; background: #007963; border-radius: inherit; }
small { display: block; white-space: normal; min-width: 160px; }
summary { cursor: pointer; font-weight: 650; }
code { color: #164962; }
</style>
</head>
<body><main>
<header><h1>]=],escape(config.title),"</h1>")
if config.context then write("<p>",escape(config.context),"</p>") end
write("</header>\n")
if config.decision then
    write('<section class="decision"><h2>Replay decision</h2><p>',escape(config.decision),"</p></section>\n")
end

for _,group in ipairs(groups) do
    local baseline=group.byArm[config.baseline]
    write("<section><h2>",escape(group.name),"</h2>\n")
    local maximum=0
    local bars={}
    local hasVisits=false
    for i,arm in ipairs(group.arms) do
        local n=summarize(arm,visits)
        if n then
            bars[i],hasVisits=n,true
            maximum=math.max(maximum,n)
        end
    end
    if hasVisits then
        write('<h3>Visits per read</h3><div class="bars">\n')
        for i,arm in ipairs(group.arms) do
            local n=bars[i]
            if n then
                local width=maximum>0 and 100*n/maximum or 0
                write(('<div class="bar"><span>%s</span><span class="track" aria-hidden="true"><span class="fill" style="width:%.4f%%"></span></span><strong>%s</strong></div>\n'):format(rowLabel(arm),width,format(n)))
            end
        end
        write("</div>\n")
    end
    local hasWall,columns=false,{}
    for _,arm in ipairs(group.arms) do
        if summarize(arm,wall) then hasWall=true end
    end
    for _,column in ipairs(extras) do
        for _,arm in ipairs(group.arms) do
            if #unique(arm,column[2])>0 then
                columns[#columns+1]=column
                break
            end
        end
    end
    write('<h3>Query and write measurements</h3><div class="scroll" tabindex="0"><table><thead><tr><th scope="col">Variant</th><th scope="col">Index</th><th scope="col">Trials</th><th scope="col">Visits / read</th><th scope="col">Rows / read</th><th scope="col">CPU / read</th><th scope="col">CPU saved / read</th>')
    if hasWall then write('<th scope="col">Wall / read</th><th scope="col">Wall time saved / read</th>') end
    write('<th scope="col">Write bytes</th><th scope="col">Extra write bytes</th></tr></thead><tbody>\n')
    local cpuSavings=delta(baseline,cpu,-1)
    local wallSavings=delta(baseline,wall,-1)
    local extraWrites=delta(baseline,bytes,1,true)
    for _,arm in ipairs(group.arms) do
        local index=table.concat(unique(arm,"index"),", ")
        write(arm==baseline and '<tr class="base">' or "<tr>","<th scope=\"row\">",rowLabel(arm),"</th><td>",
            index~="" and escape(index) or "—","</td><td>",tostring(#arm.rows),"</td>")
        cell(summarize(arm,visits),nil)
        cell(summarize(arm,returned),nil)
        cell(summarize(arm,cpu),"time")
        local n,count=summarize(arm,cpuSavings)
        cell(n,"time",count)
        if hasWall then
            cell(summarize(arm,wall),"time")
            n,count=summarize(arm,wallSavings)
            cell(n,"time",count)
        end
        cell(summarize(arm,bytes),"bytes")
        n,count=summarize(arm,extraWrites)
        cell(n,"bytes",count)
        write("</tr>\n")
    end
    write('</tbody></table></div>\n<h3>Catalog compatibility and result parity</h3><div class="scroll" tabindex="0"><table><thead><tr><th scope="col">Variant</th><th scope="col">Catalog</th><th scope="col">Evidence</th><th scope="col">Result parity</th></tr></thead><tbody>\n')
    for _,arm in ipairs(group.arms) do
        local evidence=catalogEvidence(arm)
        write('<tr><th scope="row">',rowLabel(arm),"</th><td>",escape(showStatus(arm,"catalog",catalog)),
            "</td><td>")
        if #evidence==0 then write("—") end
        for _,item in ipairs(evidence) do write("<small>",escape(item),"</small>") end
        write("</td><td>",escape(showStatus(arm,"parity",parity)),"</td></tr>\n")
    end
    write("</tbody></table></div>\n")
    if #columns>0 then
        write('<h3>Additional measurements</h3><div class="scroll" tabindex="0"><table><thead><tr><th scope="col">Variant</th>')
        for _,column in ipairs(columns) do write('<th scope="col">',escape(column[1]),"</th>") end
        write("</tr></thead><tbody>\n")
        for _,arm in ipairs(group.arms) do
            write('<tr><th scope="row">',rowLabel(arm),"</th>")
            for _,column in ipairs(columns) do
                cell(summarize(arm,function(row) return row[column[2]] end),column[3])
            end
            write("</tr>\n")
        end
        write("</tbody></table></div>\n")
    end
    local measuredCohorts={}
    for _,cohort in ipairs(byteCohorts) do
        for _,arm in ipairs(group.arms) do
            if #unique(arm,cohort[2])>0 then
                measuredCohorts[#measuredCohorts+1]=cohort
                break
            end
        end
    end
    if #measuredCohorts>0 then
        write('<h3>Extra bytes by write cohort</h3><div class="scroll" tabindex="0"><table><thead><tr><th scope="col">Variant</th>')
        for _,cohort in ipairs(measuredCohorts) do write('<th scope="col">',escape(cohort[1]),"</th>") end
        write("</tr></thead><tbody>\n")
        for _,arm in ipairs(group.arms) do
            write('<tr><th scope="row">',rowLabel(arm),"</th>")
            for _,cohort in ipairs(measuredCohorts) do
                local n,count=summarize(arm,delta(baseline,function(row) return row[cohort[2]] end,1,true))
                cell(n,"bytes",count)
            end
            write("</tr>\n")
        end
        write("</tbody></table></div>\n")
    end
    write('</section><details><summary>Trial data for ',escape(group.name),'</summary><div class="scroll" tabindex="0"><table><thead><tr><th scope="col">Variant</th><th scope="col">Trial</th><th scope="col">Visit probes</th><th scope="col">Timed reads</th><th scope="col">Visits / read</th><th scope="col">CPU / read</th><th scope="col">Write operations</th><th scope="col">Write bytes</th><th scope="col">Catalog</th></tr></thead><tbody>\n')
    for _,arm in ipairs(group.arms) do
        for _,row in ipairs(arm.rows) do
            write('<tr><th scope="row">',rowLabel(arm),"</th><td>",escape(row.trial),"</td>")
            cell(row.probeReads)
            cell(row.timedReads)
            cell(visits(row))
            cell(cpu(row),"time")
            cell(row.writeOps)
            cell(bytes(row),"bytes")
            write("<td>",catalog[row.catalog or "unchecked"],"</td></tr>\n")
        end
    end
    write("</tbody></table></div></details>\n")
end

write([=[<details><summary>How these figures are calculated</summary>
<p>Each summary cell is a median across trials with that measurement. Visits, returned rows and timing are divided by their respective read counts first. Any p95 is supplied by the replay and summarized across trials.</p>
<p>Savings and extra writes are median paired differences against arm <code>]=],escape(config.baseline),[=[</code> within each group. Pairing uses trial IDs. Extra writes are signed and require equal write operation counts when supplied. Mouse over a paired result to see its trial count.</p>
<p>A dash means the measurement or comparison is unavailable. Bytes describe the counters supplied by the workload. The catalog section identifies the check and its scope separately from timing results.</p>
]=])
if config.notes then write("<p>",escape(config.notes),"</p>\n") end
write([=[<p>Generate a report from another matched replay with <code>lua benchmarks/query-advisor-report.lua replay.csv &gt; report.html</code>. The LuaPersist developer guide describes the CSV columns.</p>
</details></main></body></html>
]=])
