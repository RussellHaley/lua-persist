package.cpath="./build/?.so;"..package.cpath
local p=require("persist")
local provider,path,layout=table.unpack(arg)
local binary=layout=="binary"
local opts={provider=provider,layout=layout,journal=provider~="memory"}
local schema={indexes={"rank"},counts={{rank=3}}}
if binary then
    schema.slot=2
    schema.fields={{"rank","integer"},{"label","bytes"}}
    schema.cover={rank={"label"}}
end
local function fails(code,fn,...)
    local ok,err=pcall(fn,...)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
local db=p.open(path,opts)
fails("UNKNOWN_COLLECTION",db.collection,db,"missing")
fails("COLLECTION_OPTIONS",db.collection,db,"items",schema)
assert(db.revision==0 and #db:list_dbs()==0)
local items=db:create("items",schema)
assert(db.revision==1 and #db:list_dbs()==1)
assert(db:collection("items")==items)
assert(items:where("rank",3):count()==0)
fails("COLLECTION_EXISTS",db.create,db,"items")
if binary then
    fails("SLOT",db.create,db,"collision",schema)
else
    assert(db:create("no_options"):count()==0)
end
db:transaction(function(tx)
    assert(tx.items==items)
    fails("UNKNOWN_COLLECTION",db.collection,db,"missing")
    fails("BUSY",db.create,db,"nested",schema)
end)
if opts.journal then
    local before=db.revision
    -- The empty catalog entry survives a close. Lookup must neither rewrite
    -- the store nor freeze the durable reaction manifest.
    db:close()
    db=p.open(path,opts)
    items=db:collection("items")
    assert(items:count()==0 and items:where("rank",3):count()==0)
    fails("COLLECTION_EXISTS",db.create,db,"items",schema)
    fails("UNKNOWN_COLLECTION",db.collection,db,"missing")
    assert(db.revision==before)
end
local seen=0
local function register()
    db:reaction("items",{watch=items,writes={},version=1,run=function(e)
        assert(#e.items==1 and e.items[1].id==-4)
        seen=seen+1
    end})
end
register()
items:insert({id=-4,rank=3,label="three"})
assert(items:where("rank",3):select("label"):first()=="three")
assert(items:where("rank",3):count()==1)
if opts.journal then
    local rev=db.revision
    db:close()
    db=p.open(path,opts)
    db:_read(function(t)
        assert(t:get("s"..items.tag)==items.schema)
    end)
    items=db:collection("items")
    register()
    assert(db:resumeReactions()==1)
    assert(db.revision==rev)
end
assert(db:dispatch()==1 and seen==1)
db:close()

if provider=="memory" and not binary then
    local fail=true
    local wrapped={open=function()
        local env=require("persist.providers.memory").open()
        local original=env.begin
        function env:begin(write)
            local tx=original(self,write)
            if write then
                local put=tx.put
                function tx:put(k,v)
                    if fail and k:sub(1,1)=="n" then error("fixture-create") end
                    return put(self,k,v)
                end
            end
            return tx
        end
        return env
    end}
    local atomic=p.open(nil,{provider=wrapped})
    local ok,err=pcall(atomic.create,atomic,"broken")
    assert(not ok and tostring(err):find("fixture-create",1,true))
    assert(atomic.revision==0 and #atomic:list_dbs()==0)
    fails("UNKNOWN_COLLECTION",atomic.collection,atomic,"broken")
    fail=false
    assert(atomic:create("broken"):count()==0)
    atomic:close()
end
print("PASS strict collection catalog",provider,layout)
