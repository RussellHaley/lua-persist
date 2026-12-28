-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/study/?.so;"..root.."build/?.so;"..package.cpath
local p=require("persist")
local provider,kind,path,mode=arg[1],arg[2],arg[3],arg[4] or "plain"
local opts={provider=provider,layout=kind=="classic" and "classic" or "binary",journal=true}
if mode~="plain" then
    opts.compression=mode:match("^([^+]+)")
    if opts.compression=="aes" then opts.compression=nil end
    if mode:find("aes") then opts.encryption={keyFile=arg[5]} end
end
local function config(slot,fields,index)
    local spec={indexes=index and {index} or {}}
    if kind~="classic" then spec.slot=slot spec.codec=kind spec.fields=fields end
    return spec
end
local contact=config(1,{{"name","bytes"},{"phone","integer"},{"blocked","boolean"}},"phone")
local message=config(2,{{"stamp","integer"},{"peer","integer"},{"read","boolean"},{"body","bytes"}},"stamp")
local job=config(3,{{"kind","bytes"},{"source","integer"}})
local receipt=config(4,{{"n","integer"}})
local d,m,c,j,r
local function open()
    d=p.open(path,opts)
    c=declare(d,"contacts",contact)
    m=declare(d,"messages",message)
    j=declare(d,"jobs",job)
    r=declare(d,"receipts",receipt)
    d:reaction("receipt",{version=1,watch=j,writes={"receipts"},run=function(e,t)
        t.receipts:insert({id=e.revision,n=#e.items})
    end})
    if d.blocked then assert(d:resumeReactions()==0) end
end
-- Deterministic synthetic mix with UTF-8, short replies, longer templates,
-- variable identifiers and 20% high entropy bytes. No personal data.
local names={"Ada","Nadia","Lin","Émile","José","小山","הילה","Maeve","Renée","Omar","Zoe"}
local snippets={"See you at the station","Could you pick up the keys?","On my way",
    "Merci, je suis déjà là","確認しました","¿Nos vemos mañana?","وصلت الآن","The workshop starts at"}
local function body(i)
    local n=i%10
    if arg[6]=="binary" or n==0 or n==1 then
        local state=i*2029
        local bytes={}
        for k=1,80+i%173 do
            state=(state ~ (state<<13)) & 0x7fffffff
            state=state ~ (state>>17)
            state=(state ~ (state<<5)) & 0x7fffffff
            bytes[k]=string.char(state & 255)
        end
        return table.concat(bytes)
    end
    if n==2 then return "OK "..i end
    local start=snippets[i%#snippets+1].." "..(i%24)..":"..("%02d"):format(i%60).." #"..i
    if n>=7 then return start.." "..names[i%#names+1]..", please confirm the delivery window for order "..(i*1231).." before leaving the building. Reply with your reference number." end
    return start
end
local function timed(op,n,fn)
    local total=0
    for i=1,n do
        local start=clock_ns()
        fn(i)
        local dt=clock_ns()-start
        total=total+dt
        record_time(i,dt)
    end
    finish_time(op,n)
end
open()
local function seed(op,n,col,make)
    timed(op,n//25,function(batch)
        local rows={}
        for id=batch*25-24,batch*25 do rows[#rows+1]=make(id) end
        d:transaction(function() for _,row in ipairs(rows) do col:insert(row) end end)
        if col==j then assert(d:dispatch()==1 and not d.blocked) end
    end)
end
seed("contacts",1000,c,function(i) return {id=i,name=names[i%#names+1].." "..i,phone=100000+i,blocked=i%29==0} end)
seed("messages",10000,m,function(i) return {id=i,peer=i%1000,stamp=i,read=false,body=body(i)} end)
seed("jobs",1000,j,function(i) return {id=i,kind="refresh",source=i} end)
timed("update",100,function(i) m:update(i*97,{read=true}) end)
local metrics=d.env:metrics()
print("STATS",metrics.bytes,metrics.syncs,metrics.peakPages or 0,metrics.workspace or 0)
d:close()
timed("reopen",1,open)
timed("get",500,function(i)
    local id=1+(i*7919)%10000
    assert(m:get(id).stamp==id)
end)
local q=m:orderByDescending("stamp"):take(20)
timed("latest20",100,function()
    local window=q:toTable()
    assert(#window==20 and window[20].id==9981)
end)
usage(metrics.sqliteHeap or 0,metrics.peakPages or 0)
assert(c:count()==1000 and j:count()==1000 and r:count()==40 and #d.errors==0)
assert(c:where("phone",100253):first().id==253)
assert(m:each(function(row)
    local i=row.id
    assert(row.body==body(i) and row.peer==i%1000 and row.stamp==i)
    assert(row.read==(i<=9700 and i%97==0))
end)==10000)
d:close()
print("PASS")
