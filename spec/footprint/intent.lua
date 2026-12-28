-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
package.path="./?.lua;./?/init.lua"
package.cpath="./build/?.so;"..package.cpath
local p=require("persist")
for _,n in ipairs({1,25}) do
    local sizes={}
    for i=1,2 do
        local path=arg[1].."-"..n.."-"..i
        local function open(fail)
            local db=p.open(path,{provider="tree",journal=true,compactJournal=i==2})
            local c=declare(db,"jobs")
            db:reaction("activity",{watch=c,writes={},version=1,run=function(e)
                assert(#e.items==n and e.items[1].id==1)
                e.items[1].id=0
                if fail then error("retry") end
            end})
            if db.blocked then assert(db:resumeReactions()==1) end
            return db,c
        end
        local db,c=open(true)
        c:insertMany(n,function(j,r) r.id=j end)
        sizes[i]=db:_read(function(tx)
            local bytes=0
            for _,prefix in ipairs({"C","Q"}) do
                for _,v in tx:cursor(prefix,false) do bytes=bytes+#v end
            end
            return bytes
        end)
        db:dispatch()
        assert(db.blocked and db.queue[1].items[1].id==1)
        db:close()
        db=open(false)
        assert(db:dispatch()==1 and #db.queue==0 and #db.errors==0)
        db:close()
    end
    assert(sizes[2]<sizes[1])
    print("PASS intent bytes",n,sizes[1],sizes[2])
end
