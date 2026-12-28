-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local p=require("persist")
local n=257
local failures={}

local function check(name,fn)
    local ok,err=pcall(fn)
    if not ok then failures[#failures+1]=name..": "..tostring(err) end
end

local function rejects(code,fn,...)
    local ok,err=pcall(fn,...)
    assert(not ok and tostring(err):find("PERSIST."..code,1,true),tostring(err))
end

local function open(notifications)
    local db=p.open(nil,{provider="memory",notifications=notifications})
    return db,declare(db,"items",{})
end

local function fill(i,row)
    row.id=i
    row.value=i
end

local function watch(db,c)
    local deliveries,items=0,{}
    db:reaction("items-changed",{watch=c,writes={},run=function(event)
        deliveries=deliveries+1
        items=event.items
    end})
    return function(count)
        assert(db:dispatch()==1 and #db.errors==0)
        assert(deliveries==1 and #items==count)
        local seen={}
        for _,item in ipairs(items) do
            assert(item.operation=="insert" and not seen[item.id])
            seen[item.id]=true
        end
        for i=1,count do assert(seen[i]) end
    end
end

check("legacy reaction batch",function()
    local db,c=open({maxChanges=300,maxWrites=300})
    local delivered=watch(db,c)
    assert(c:insertMany(n,fill)==n and c:count()==n)
    delivered(n)
    db:close()
end)

check("explicit reaction cap",function()
    local db,c=open({maxChanges=300,maxWrites=300,maxReactionItems=n-1})
    local delivered=watch(db,c)
    rejects("REACTION_LIMIT",c.insertMany,c,n,fill)
    assert(c:count()==0 and db:dispatch()==0)
    assert(c:insertMany(n-1,fill)==n-1 and c:count()==n-1)
    delivered(n-1)
    db:close()
end)

check("caught missing update",function()
    local db,c=open()
    db:transaction(function()
        rejects("MISSING",c.update,c,1,{value=2})
        c:insert({id=1,value=3})
    end)
    assert(c:get(1).value==3)
    db:close()
end)

check("caught missing conditional update",function()
    local db,c=open()
    c:insert({id=1,value=1})
    local _,rev=c:getWithRevision(1)
    db:transaction(function()
        rejects("CONFLICT",c.updateIf,c,2,{value=2},rev)
        c:insert({id=2,value=3})
    end)
    assert(c:get(2).value==3)
    db:close()
end)

check("caught write errors",function()
    local db,c=open()
    c:insert({id=1,value=1})
    local _,rev=c:getWithRevision(1)
    c:update(1,{value=2})
    local function aborts(code,fn,...)
        local args=table.pack(...)
        rejects("ABORTED",db.transaction,db,function()
            c:insert({id=2,value=3})
            rejects(code,fn,c,table.unpack(args,1,args.n))
        end)
        assert(c:get(2)==nil and c:get(1).value==2)
    end
    aborts("CONFLICT",c.updateIf,1,{value=3},rev)
    aborts("DUPLICATE",c.insert,{id=1,value=3})
    aborts("MISSING",c.delete,3)
    db:close()
end)

check("nested writes in legacy insertMany",function()
    local db,c=open({maxChanges=300,maxWrites=300})
    local side=declare(db,"side",{})
    side:insert({id=1,value=1})
    assert(c:insertMany(n,function(i,row)
        if i==2 then
            c:update(1,{value=10})
            side:delete(1)
            side:insert({id=2,value=c:get(1).value})
        end
        fill(i,row)
    end)==n)
    assert(c:count()==n and c:get(1).value==10)
    assert(side:count()==1 and side:get(1)==nil and side:get(2).value==10)
    db:close()
end)

assert(#failures==0,table.concat(failures,"\n"))
print("PASS 0.4 SDK compatibility",_VERSION)
