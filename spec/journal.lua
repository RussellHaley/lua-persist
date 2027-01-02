-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root=arg[0]:match("^(/data/)") or "./"
package.path=root.."?.lua;"..root.."?/init.lua;"..package.path
package.cpath=root.."build/?.so;"..package.cpath
local p=require("persist")
local provider,path,phase=arg[1],arg[2],arg[3]
local function register(version,fail)
    local opts={provider=provider,journal=true}
    if arg[4] then
        opts.compression="lz4"
        opts.encryption={keyFile=arg[4]}
    end
    local d=p.open(path,opts)
    local m,s,b=declare(d,"messages"),declare(d,"summary"),declare(d,"badge")
    d:reaction("summarize",{watch=m,writes={"summary"},version=version,run=function(ev,t)
        assert(ev.chain==1 and ev.depth==1)
        t.summary:insert({id=1,count=t.messages:count()})
        if fail then error("simulated failure") end
    end})
    d:reaction("display",{watch=s,writes={"badge"},version=1,run=function(ev,t)
        assert(ev.chain==1 and ev.depth==2)
        t.badge:insert({id=1,count=t.summary:get(1).count})
    end})
    d:reaction("noop",{watch=b,writes={},version=1,run=function(ev)
        assert(ev.depth==3 and ev.chain==1)
    end})
    return d,m,s,b
end
if phase=="version" then
    -- A fresh process must reject an ordinary open before loading any
    -- journal code, including for an encrypted store.
    local ordinary={provider=provider}
    if arg[4] then ordinary.compression,ordinary.encryption="lz4",{keyFile=arg[4]} end
    local opened,why=pcall(p.open,path,ordinary)
    assert(not opened and tostring(why):find("PERSIST.JOURNAL_REQUIRED",1,true))
    assert(not package.loaded["persist.journal"])
end
local d,m,s,b=register(phase=="version" and 2 or 1,phase=="fail")
if phase=="write" then
    m:insert({id=1})
    assert(#d.queue==1 and not s:any())
elseif phase=="version" then
    assert(not pcall(d.resumeReactions,d))
    assert(not pcall(m.insert,m,{id=2}))
    assert(not pcall(p.open,path,{provider=provider}))
elseif phase=="fail" then
    assert(d:resumeReactions()==1)
    d:dispatch()
    assert(d.blocked and #d.errors==1 and not s:any() and m:any())
elseif phase=="first" then
    assert(d:resumeReactions()==1 and d:dispatch()==1)
    assert(s:any() and not b:any())
elseif phase=="recover-noop" then
    assert(d:resumeReactions()==1 and d:dispatch()==1 and b:count()==1)
elseif phase=="finish" then
    assert(d:resumeReactions()==1 and d:dispatch()==1 and d:dispatch()==1)
    assert(b:get(1).count==1)
else
    assert(d:resumeReactions()==0 and d:dispatch()==0 and b:count()==1)
end
d:close()
print("PASS journal "..provider.." "..phase)
