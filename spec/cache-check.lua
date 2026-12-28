-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local path,key=arg[1],arg[2]
local function rejected(code,fn,...)
    local ok,err=pcall(fn,...)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end
rejected("CACHE_PROVIDER",p.open,nil,{provider="memory",cachePages=32})
for _,n in ipairs({0,1,15,17,31,2049,3.5,"32",false}) do
    rejected("CACHE_LIMIT",p.open,path,{provider="tree",cachePages=n})
end
local opts={provider="tree",compression="lz4",layout="binary",encryption={keyFile=key},cachePages=64}
local d=p.open(path,opts)
local schema={slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}}
local c=declare(d,"messages",schema)
local body=("secret"):rep(48)
for j=0,99 do
    d:transaction(function()
        for i=j*10+1,j*10+10 do c:insert({id=i,body=body,stamp=i}) end
        rejected("BUSY",d.cacheLimit,d,16)
    end)
end
for i=1,1000 do assert(c:get((i*43)%1000+1).body==body) end
local m=d:cacheStats()
assert(m.cachePages>16 and m.cachePages<=64 and m.hits>0)
rejected("CACHE_LIMIT",d.cacheLimit,d,63)
rejected("CACHE_PURGE",d.cacheLimit,d,16,"bad")
d:cacheLimit(16,true)
assert(d:cacheStats().cachePages==16 and d:cacheStats().nativeBytes<m.nativeBytes)
d:cacheLimit(128)
for i=1,1000 do assert(c:get((i*43)%1000+1).stamp==(i*43)%1000+1) end
assert(d:cacheStats().cachePages>16)
assert(c:orderByDescending("stamp"):first().id==1000)
c:update(1,{body="new"})
assert(c:get(1).body=="new")
d:close()
rejected("BUSY",d.cacheStats,d)
d=p.open(path,opts)
c=declare(d,"messages",schema)
assert(c:get(1).body=="new" and c:get(2).body==body)
d:close()
print("PASS Lua cache budgets, validation, busy guard, purge, regrowth, update and reopen")
