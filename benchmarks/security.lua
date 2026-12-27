-- Standalone paired security-mode measurements.
package.path="./?.lua;./?/init.lua;"..package.path
package.cpath="./build/host/pool/?.so;"..package.cpath
local persist=require("persist")
local mode,path,provider=arg[1],arg[2],arg[3]
assert((mode=="standard" or mode=="private" or mode=="secret") and path)
assert(mode=="secret" and provider=="inert" or
    mode~="secret" and (provider=="mbedtls" or provider=="openssl"))

local function measure(name,n,work)
    local before=collectgarbage("count")
    for i=1,n do
        local start=clock_ns()
        work(i)
        record_time(i,clock_ns()-start)
    end
    finish_time(name,n)
    local after=collectgarbage("count")
    print(string.format("STATE,%s,%d,%d",name,math.floor(before*1024),math.floor(after*1024)))
end

if mode=="secret" then
    local state={handle=io.stdin}
    local guard={
        authority=function() return "security-benchmark" end,
        valid=function(_,token) return token==1 end,
        authorize=function(_,request,token) return request.handle==state.handle and token==1 end,
    }
    local provider={
        qualified=function() return true end,
        validate=function(_,handle,operation) return handle==state.handle and operation=="verify" end,
        invoke=function(_,operation) assert(operation=="verify") return false end,
        retire=function() return true end,
    }
    local function open()
        return persist.open(nil,{security="secret",policy=guard,secretProvider=provider,
            secretOperations={verify={result="boolean"}}})
    end
    local owner=open()
    measure("invoke",1000,function()
        local ok,result=owner:request(1,"verify",state.handle)
        assert(ok and result==false)
    end)
    measure("deny",1000,function()
        local ok,err=owner:request(1,"verify",io.stderr)
        assert(not ok and err.code=="DENIED")
    end)
    measure("reopen",20,function()
        assert(owner:retire())
        owner=open()
    end)
    assert(owner:retire())
    collectgarbage("collect")
    usage(0,0)
    print("PASS")
    return
end

local schema={slot=1,indexes={"stamp"},fields={
    {"stamp","integer"},{"body","bytes"},{"seen","boolean","optional"},
}}
local function body(id) return ("record-"..id):rep(12) end
local encryption={keyRef=require("crypto_provider").key(provider)}
local opts={provider="tree",layout="binary",compression="lz4",encryption=encryption}

-- Setup is outside operation timings. Every arm starts from identical records.
local seed=persist.open(path,opts)
local rows=seed:collection("items",schema)
for group=1,40 do
    rows:insertMany(25,function(i,row)
        local id=(group-1)*25+i
        row.id=id row.stamp=id row.body=body(id) row.seen=id%2==0
    end)
end
assert(rows:count()==1000 and rows:get(1000).body==body(1000))
assert(seed:syncAndClose())

local guard={live=true}
function guard:authority() return "security-benchmark" end
function guard:valid(token) return token==1 and self.live end
function guard:authorize(request)
    return request.collection=="items"
end

local db,owner,c
local function open()
    if mode=="standard" then
        db=persist.open(path,opts)
        c=db:collection("items",schema)
    else
        local private={provider=opts.provider,layout=opts.layout,compression=opts.compression,
            encryption=opts.encryption,security="private",policy=guard,
            privateCollections={items={schema=schema,fields={"stamp","body"},order={"stamp"},
                writes={insert={"stamp","body"},update={"body"},delete=true}}}}
        owner=persist.open(path,private)
    end
end
local function close()
    if mode=="standard" then assert(db:syncAndClose())
    else assert(owner:syncAndClose()) end
end
open()

local function point(i)
    local id=1+(i*7919)%1000
    if mode=="standard" then assert(c:get(id).body==body(id))
    else
        local ok,row=owner:request(1,function(d)
            local value=assert(d:collection("items"):get(id))
            assert(value.stamp==id and value.body==body(id) and value.seen==nil)
            return value
        end)
        assert(ok and row.body==body(id))
    end
end
measure("point",1000,point)

local function projected(i)
    local id=1+(i*7919)%1000
    if mode=="standard" then
        local row=c:where("stamp",id):requireIndex():select({"stamp","body"}):first()
        assert(row.stamp==id and row.body==body(id) and row.seen==nil)
    else
        local ok,row=owner:request(1,function(d)
            local value=assert(d:collection("items"):get(id))
            assert(value.stamp==id and value.body==body(id) and value.seen==nil)
            return value
        end)
        assert(ok and row.body==body(id))
    end
end
measure("projected",1000,projected)

measure("batch100",100,function(group)
    local ids={}
    for i=1,100 do ids[i]=1+((group*100+i)*7919)%1000 end
    if mode=="standard" then
        local values=c:getMany(ids)
        assert(#values==100 and values[1].value.body and values[100].value.body)
    else
        local ok,values=owner:request(1,function(d)
            local result=d:collection("items"):getMany(ids)
            assert(#result==100 and result[1].value.body and result[100].value.body)
            assert(result[1].value.seen==nil)
            return result
        end)
        assert(ok and #values==100)
    end
end)

local function ordered()
    if mode=="standard" then
        local values=c:orderBy("stamp"):requireIndex():select({"stamp","body"}):take(20):toTable()
        assert(#values==20 and values[1].stamp==1 and values[20].stamp==20 and values[1].body)
    else
        local ok,values=owner:request(1,function(d)
            local result=d:collection("items"):ordered("stamp",20)
            assert(#result==20 and result[1].stamp==1 and result[20].stamp==20)
            assert(result[1].body and result[1].seen==nil)
            return result
        end)
        assert(ok and #values==20)
    end
end
measure("ordered20",100,ordered)

measure("insert100",100,function(i)
    local id=1000+i
    local row={id=id,stamp=id,body=body(id)}
    if mode=="standard" then
        row.seen=false
        c:insert(row)
    else
        local ok,result=owner:request(1,function(d) return d:collection("items"):insert(row) end)
        assert(ok and result==true)
    end
end)

measure("update100",100,function(i)
    local id=1000+i
    local patch={body="updated-"..i}
    if mode=="standard" then
        local _,revision=c:getWithRevision(id)
        assert(c:updateIf(id,patch,revision))
    else
        local ok,revision=owner:request(1,function(d)
            local _,value=d:collection("items"):getWithRevision(id)
            return value
        end)
        assert(ok and math.type(revision)=="integer")
        ok=owner:request(1,function(d) return d:collection("items"):updateIf(id,patch,revision) end)
        assert(ok)
    end
end)

measure("delete100",100,function(i)
    local id=1000+i
    if mode=="standard" then
        local _,revision=c:getWithRevision(id)
        assert(c:deleteIf(id,revision))
    else
        local ok,revision=owner:request(1,function(d)
            local _,value=d:collection("items"):getWithRevision(id)
            return value
        end)
        assert(ok and math.type(revision)=="integer")
        ok=owner:request(1,function(d) return d:collection("items"):deleteIf(id,revision) end)
        assert(ok)
    end
end)

if mode=="private" then
    guard.live=false
    measure("deny",1000,function(i)
        local id=1+(i*7919)%1000
        local ok,err=owner:request(1,function(d) return d:collection("items"):get(id) end)
        assert(not ok and err.code=="DENIED")
    end)
    guard.live=true
end

measure("reopen",20,function() close() open() end)
close()

local verify=persist.open(path,opts)
local items=verify:collection("items",schema)
assert(items:count()==1000 and items:get(1).body==body(1) and not items:get(1001))
assert(verify:syncAndClose())
collectgarbage("collect")
usage(0,0)
print("PASS")
