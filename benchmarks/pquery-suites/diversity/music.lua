return function(c,op,n,stats)
    local q
    if op=="stream_groups" or op=="materialized_groups" then
        q=c.tracks:where("played",false):orderBy("albumId")
        if stats then q=stats(q) end
        local out={}
        local function emit(k,v)
            out[#out+1],out[#out+2]=k,v
            return #out<40
        end
        if op=="stream_groups" then
            local _,s=q:eachCountBy("albumId",emit)
            return out,s
        end
        local groups,s=q:countBy("albumId")
        local keys={}
        for k in pairs(groups) do keys[#keys+1]=k end
        table.sort(keys)
        for _,k in ipairs(keys) do if not emit(k,groups[k]) then break end end
        return out,s
    elseif op=="distinct_albums" then
        q=c.tracks:distinct("albumId"):take(20)
    elseif op=="distinct_artists" then
        q=c.albums:distinct("artistId"):take(20)
    elseif op=="unplayed_albums" then
        q=c.albums:whereNot("id",c.tracks:where("played",true),"albumId"):select("id"):take(20)
    else
        local kind,percent=op:match("^(%a+)_(%d+)$")
        local pair=assert(({[0]=0,[10]=1,[50]=2,[90]=3,[100]=4})[tonumber(percent)])
        local a=c.membership:where("playlistId",pair*2+1):distinct("trackId")
        local b=c.membership:where("playlistId",pair*2+2):distinct("trackId")
        if kind=="intersect" then q=a:intersect(b)
        elseif kind=="except" then q=a:except(b)
        elseif kind=="union" then q=a:union(b)
        else error(op) end
        if stats then q=stats(q) end
        local count,s=q:count()
        return {count},s
    end
    if stats then q=stats(q) end
    return q:toTable()
end
