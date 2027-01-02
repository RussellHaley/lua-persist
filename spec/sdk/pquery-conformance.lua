-- A repeatable differential test. The oracle uses only basic Lua operations.
if not arg[4] then package.cpath="./build/?.so;"..package.cpath end
local p=require("persist")
local provider,path,layout,key=table.unpack(arg)
local opts={provider=provider,layout=layout}
if key then opts.encryption={keyFile=key} opts.compression="lz4" end
local db=p.open_or_new(path,opts)
local function create(name,slot,fields,indexes)
    local schema={indexes=indexes}
    if layout=="binary" then schema.slot,schema.fields=slot,fields end
    return db:create(name,schema)
end
local people=create("people",1,{{"active","boolean"}},{"active"})
local teams=create("teams",2,{{"size","integer"}})
local items=create("items",3,{{"owner","integer"},{"team","integer"},{"score","integer"}},{"owner","score"})
local seed,model=80808,{}
local function random(n)
    seed=seed*48271%2147483647
    return 1+seed%n
end
db:transaction(function()
    for i=1,9 do people:insert{id=i,active=i%2==1} end
    for i=1,3 do teams:insert{id=i,size=2*i} end
end)
local function active(i) return i<=9 and i%2==1 end
local function check()
    local ids,expected,seen,counts,total,chosen={},{},{},{},0,0
    for id=1,64 do
        local row=model[id]
        local got=items:get(id)
        if row then
            assert(got and got.owner==row.owner and got.score==row.score and got.team==row.team)
            seen[row.owner]=true
            counts[row.owner]=(counts[row.owner] or 0)+1
            total=total+row.score
            if active(row.owner) then
                ids[#ids+1]=id
                expected[#expected+1]=id*100+10*row.owner+2*row.team
                chosen=chosen+row.score
            end
        else assert(not got) end
    end
    local enabled=people:filter("active",true)
    local match=items:where("owner",enabled)
    local function same(a,b)
        assert(#a==#b)
        for i,v in ipairs(a) do assert(v==b[i],i) end
    end
    same(match:orderBy("id"):map("id"):toArray(),ids)
    assert(items:sum("score")==total and match:sum("score")==chosen)
    same(items:orderBy("id"):join(enabled,"owner"):join(teams,"team")
        :map(function(r,u,t) return r.id*100+10*u.id+t.size end):toArray(),expected)
    local actual=items:countBy("owner")
    local missing,orphans={},{}
    for i=1,12 do
        assert(actual[i]==counts[i])
        if i<=9 and not seen[i] then missing[#missing+1]=i end
        if i>9 and seen[i] then orphans[#orphans+1]=i end
    end
    same(people:whereNot("id",items,"owner"):orderBy("id"):select("id"):toTable(),missing)
    same(items:distinct("owner"):except(people:select("id")):toTable(),orphans)
end
check()
for batch=1,20 do
    db:transaction(function()
        for i=1,16 do
            local id=random(64)
            if not model[id] then
                local r={id=id,owner=random(12),team=random(3),score=random(20)}
                items:insert{id=id,owner=r.owner,team=r.team,score=r.score}
                model[id]=r
            elseif random(3)==1 then
                items:delete(id)
                model[id]=nil
            else
                local r=model[id]
                r.owner,r.score=random(12),random(20)
                items:update(id,{owner=r.owner,score=r.score})
            end
        end
    end)
    check()
    local ok,err=pcall(function()
        db:transaction(function()
            items:insert{id=65,owner=1,team=1,score=1}
            items:deleteMany():where("owner",1):execute()
            error("model rollback")
        end)
    end)
    assert(not ok and tostring(err):find("model rollback",1,true) and not items:get(65),tostring(err))
    check()
    local enabled=people:where("active",true)
    local n=0
    for id,r in pairs(model) do
        if active(r.owner) then
            n=n+1
            if batch%4==0 then model[id]=nil else r.score=batch+20 end
        end
    end
    local patch={score=batch+20}
    if batch%4==0 then assert(items:deleteMany():where("owner",enabled):execute()==n)
    elseif batch%2==0 then assert(items:updateMany(patch):where("owner",enabled):execute()==n)
    else assert(items:updateMany(items:where("owner",enabled),patch)==n) end
    if batch%5==0 and provider~="memory" then
        if provider=="tree" or provider=="mapped" then assert(db:syncAndClose()) else db:close() end
        db=p.open(path,opts)
        items,people,teams=db:collection("items"),db:collection("people"),db:collection("teams")
    end
    check()
end
db:close()
print("PASS model",provider,layout,320,61)
