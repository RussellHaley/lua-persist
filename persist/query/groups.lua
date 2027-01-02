-- Materialized groups and counts, including streaming ordered counts.
local keys=require("persist.query.keys")
local check,finish,fieldName,callback=keys.check,keys.finish,keys.fieldName,keys.callback
local value,sortedKeys=keys.value,keys.sortedKeys
local ordered,keyIndex,integerKey,visitKeys=keys.ordered,keys.keyIndex,keys.integerKey,keys.visitKeys
local M={}

local function group(q,field,counts)
    check(q)
    fieldName(field)
    local groups={}
    local _,stats=q:each(function(row)
        local key=value(row,field)
        if counts then groups[key]=(groups[key] or 0)+1
        else
            local rows=groups[key]
            if not rows then rows={} groups[key]=rows end
            rows[#rows+1]=row
        end
    end)
    return finish(groups,stats)
end
function M.groupBy(q,field) return group(q,field,false) end

local function keyStats(q,plan)
    local s={index=plan.index,covering=true,indexOnly=true,visited=0,returned=0,primaryFetches=0,
        decodedBytes=0,physicalBytes=false}
    if q.stats and q.db.capture then q.db.capture.stats=s end
    if q.db.provider=="tree" or q.db.provider=="mapped" then s.indexSeeks=1 end
    return s
end

-- A materialized count needs only its output table. Keep a single cursor
-- throughout, even when one hot group precedes many singleton groups.
function M.countBy(q,field)
    local db=check(q)
    fieldName(field)
    if not q.projection and not db.tuner and (q.base or q).flat then
        local input,stream=ordered(q,field)
        local plan=stream and keyIndex(input,field)
        if plan then
            local groups,s={},keyStats(q,plan)
            db:_read(function(tx)
                visitKeys(tx,input,plan,function(k)
                    groups[k]=(groups[k] or 0)+1
                    s.returned=s.returned+1
                end,function() s.visited=s.visited+1 end)
            end,true)
            return finish(groups,q.stats and s)
        end
    end
    return group(q,field,true)
end

-- On PTree count an entire matching flag run without primary reads. Start
-- sequentially for short groups. At a dense group, recount just that prefix
-- and seek over the other flag. The duplicate reads count as work.
local function treeGroups(tx,plan,emit,s)
    local prefix,tag=plan.prefix,plan.tag
    if tag and plan.compact and tx.nextFlag then
        local token,n
        s.indexSeeks=0
        repeat
            token,n=tx:nextFlag(prefix,token,n and n>0,tag)
            s.indexSeeks=s.indexSeeks+1
            if not token then return end
            s.visited=s.visited+(n>0 and n or 1)
            if n>0 then
                s.returned=s.returned+n
                if emit(integerKey(token,1,true),n)==false then return end
            end
        until false
    end
    local offset=#prefix+1
    local cursor=tx:cursor(prefix,false)
    local last,n,run=nil,0,0
    while true do
        local k=cursor()
        if not k then
            if n>0 then emit(last,n) end
            return
        end
        s.visited=s.visited+1
        local v,pos=integerKey(k,offset,plan.compact)
        if last~=v then
            if n>0 and emit(last,n)==false then return end
            last,n,run=v,0,0
        end
        run=run+1
        if tag and run==32 then
            s.returned=s.returned-n
            local nextKey=require("persist.query.planner").successor
            while k and k:sub(1,offset-1)==prefix do
                local group=k:sub(1,pos-1)
                local chosen=group..string.char(tag)
                n=0
                for _ in tx:cursor(chosen,false) do n=n+1 end
                s.indexSeeks=s.indexSeeks+1
                s.visited,s.returned=s.visited+n,s.returned+n
                if n>0 and emit(v,n)==false then return end
                k=tx:seek(nextKey(group),false,false)
                s.indexSeeks=s.indexSeeks+1
                if k and k:sub(1,offset-1)==prefix then
                    s.visited=s.visited+1
                    v,pos=integerKey(k,offset,plan.compact)
                end
            end
            return
        end
        if not tag or k:byte(pos)==tag then n,s.returned=n+1,s.returned+1 end
    end
end

function M.eachCountBy(q,field,fn)
    local db=check(q)
    fieldName(field)
    callback(fn)
    local input,stream=ordered(q,field)
    local count,stats=0,nil
    local function emit(k,n)
        count=count+1
        return fn(k,n)
    end
    db:_read(function(tx)
        local last,n,done=nil,0,false
        local counts
        if not stream then counts={} end
        local function accept(key,match)
            if counts then counts[key]=(counts[key] or 0)+1 return end
            if last~=key then
                if n>0 and emit(last,n)==false then done=true return false end
                last,n=key,0
            end
            if match~=false then n=n+1 end
        end
        local plan=stream and not q.projection and keyIndex(input,field)
        if plan then
            local s=keyStats(q,plan)
            if q.stats then stats=s end
            if db.provider=="tree" or db.provider=="mapped" then
                return treeGroups(tx,plan,emit,s)
            end
            visitKeys(tx,input,plan,function(k,match)
                if match then s.returned=s.returned+1 end
                return accept(k,match)
            end,function() s.visited=s.visited+1 end,true)
        else
            local _,s=require("persist.query.executor")._visitIn(tx,input,function(row)
                return accept(value(row,field))
            end)
            stats=s
        end
        if counts then
            for _,key in ipairs(sortedKeys(counts)) do
                if emit(key,counts[key])==false then break end
            end
        elseif n>0 and not done then emit(last,n) end
    end,true)
    if stats then stats.groups,stats.streaming=count,stream end
    return finish(count,stats)
end

return M
