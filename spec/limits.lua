-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local p=require("persist")
local provider,path=arg[1],arg[2]
local function setup()
    local d=p.open(path,{provider=provider,journal=true,notifications={maxJobs=2}})
    local a,b,c,e=declare(d,"a"),declare(d,"b"),declare(d,"c"),declare(d,"e")
    local function link(src,dst)
        d:reaction(src.name..dst.name,{version=1,watch=src,writes={dst.name},run=function()
            dst:insert({id=1})
        end})
    end
    link(a,b)
    link(a,c)
    link(c,e)
    return d,a,b,c,e
end
local d,a,b,c,e=setup()
a:insert({id=1})
assert(d:dispatch(1)==1 and b:any())
d:close()
d,a,b,c,e=setup()
assert(d:resumeReactions()==1)
d:dispatch(1)
assert(d.blocked and d.errors[1].code=="PERSIST.JOB_LIMIT" and b:any() and not c:any() and not e:any())
d:close()
d,a,b,c,e=setup()
assert(d:resumeReactions()==1 and not c:any())
d:close()
if provider=="tree" or provider=="mapped" or provider=="sqlite" then
    d=p.open(path..".overflow",{provider=provider,journal=true})
    a=declare(d,"a")
    d:reaction("x",{version=1,watch=a,writes={},run=function() end})
    local ok,msg=pcall(function()
        d:transaction(function()
            for i=1,100 do a:insert({id=i}) end
        end)
    end)
    assert(not ok and tostring(msg):find("PERSIST.VALUE_LIMIT",1,true),msg)
    assert(d.revision==0 and #d.queue==0 and not a:any())
    a:insert({id=1})
    assert(d:dispatch()==1)
    d:close()
end
print("PASS limits "..provider)
