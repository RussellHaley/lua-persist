-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local phase,path=arg[1],arg[2]
local root=phase=="upgrade" and "." or "build/cost/rc1"
package.path=root.."/?.lua;"..root.."/?/init.lua"
package.cpath="build/?.so"
local p=require("persist")
local opts={provider="tree",layout="binary"}
local schema={slot=1,fields={{"unread","boolean"},{"account","integer"},{"time","integer"}},
    indexes={{name="inbox",fields={"account","time"}}}}
local a=p.open(path,opts)
local src=declare(a,"mail",schema)
local function top(c) return c:where("account",1):orderByDescending("time"):page(12) end
if phase=="seed" then
    src:insertMany(100,function(i,r)
        r.id=i r.account=i%2 r.time=i//3 r.unread=i%5==0
    end)
elseif phase=="upgrade" then
    local step=require("persist.rebuild")
    local function open()
        local b=p.open(path.."-new",opts)
        return b,declare(b,"mail",schema)
    end
    schema.indexes[1].compact=true
    schema.counts={{unread=true},{unread=true,account=1}}
    assert(not pcall(a.collection,a,"mail",schema))
    local b,dst=open()
    assert(not step(src,dst,"rc1",20))
    b:close()
    b,dst=open()
    for i=2,6 do
        local done,n=step(src,dst,"rc1",20)
        assert(done==(i==6) and n==math.min(100,20*i))
    end
    local x,y=top(src),top(dst)
    for i=1,12 do assert(x.rows[i].id==y.rows[i].id) end
    local q=dst:where("unread",true)
    assert(q:count()==20 and q:where("account",1):count()==10)
    local rev=b.revision
    local ok,e=pcall(b.transaction,b,function()
        dst:update(5,{unread=false,time=999})
        local t=b.writer
        local put=t.put
        function t:put(k,v)
            if k==dst.countKey then error("injected") end
            put(self,k,v)
        end
    end)
    assert(not ok and tostring(e):find("injected") and b.revision==rev)
    b:close()
    b,dst=open()
    assert(dst:get(5).unread and dst:where("unread",true):count()==20 and top(dst).rows[1].id==99)
    b:close()
else
    assert(top(src).rows[1].id==99 and src:where("unread",true):count()==20)
end
a:close()
print("PASS RC1 transfer",phase)
