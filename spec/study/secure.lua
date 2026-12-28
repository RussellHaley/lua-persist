-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
local p=require("persist")
local mode,path,phase,key=arg[1],arg[2],arg[3],arg[4]
local opts={provider="tree",layout="binary",compression=mode}
if key then opts.encryption={keyFile=key} end
local d=p.open(path,opts)
local c=declare(d,"messages",{slot=1,fields={{"body","bytes"},{"stamp","integer"}},indexes={"stamp"}})
local function body(i) return "sentinel_private_"..i..("abc"):rep(i%50+30) end
if phase=="seed" then
    for k=0,7 do
        d:transaction(function()
            for i=k*20+1,k*20+20 do c:insert({id=i,body=body(i),stamp=i}) end
        end)
    end
elseif phase=="update" then
    c:update(1,{body="updated"})
else
    assert(phase=="before" or phase=="after")
    assert(c:orderByDescending("stamp"):first().id==160)
    for i=1,160 do
        assert(c:get(i).body==(i==1 and phase=="after" and "updated" or body(i)))
    end
end
d:close()
print("PASS "..phase)
