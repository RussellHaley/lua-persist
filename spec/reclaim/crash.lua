-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua"
local mode,path,action=arg[1],arg[2],arg[3]
local opts={provider="tree",trimBytes=1,mergeLeaves=action=="merge"}
if mode~="classic" then opts.compression=mode end
if arg[4] then opts.encryption={keyFile=arg[4]} end
local d=require("persist").open(path,opts)
local c=declare(d,"items")
if action=="seed" then
    c:insertMany(60,function(i,r) r.id=i r.body=string.rep("body"..i,120) end)
elseif action=="delete" or action=="merge" then
    d:transaction(function() for i=2,60 do c:delete(i) end end)
elseif action=="compact" then
    for i=1,100 do if d:compactStep(2) then break end assert(i<100) end
else
    local n=tonumber(action)
    assert(c:count()==n and d.revision==(n==60 and 1 or 2))
    for i=1,n do assert(c:get(i).body==string.rep("body"..i,120)) end
end
d:close()
