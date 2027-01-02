return function(c,op,n,stats)
    local r,d,a=c.readings,c.devices,c.alerts
    local q
    if op=="latest_abnormal" then
        q=r:where("abnormal",true):orderByDescending("stamp"):thenByDescending("id"):take(20):select("id")
    elseif op=="negative_extremes" then
        q=r:where("value",-1000000):orderBy("id"):take(20):select("id")
    elseif op=="device_summary" then
        q=r:where("deviceId",1)
        if stats then q=stats(q) end
        local s,st=q:sum("value")
        local low=q:min("value")
        local high=q:max("value")
        local count=q:count()
        return {s,low or 0,high or 0,count},st
    elseif op=="stopped" then
        local seen={}
        r:between("stamp",math.max(1,n//32),n):each(function(v) seen[v.deviceId]=true end)
        q=d:where("enabled",true):where(function(v) return not seen[v.id] end):orderBy("id"):take(20):select("id")
    elseif op=="window" or op=="bounded_window" then
        local lo=n//64
        q=r:between("stamp",lo,lo+12):orderByDescending("stamp"):thenByDescending("id"):take(20):select("id")
        if op=="bounded_window" then q=q:requireBounded(64) end
    elseif op=="device_seek" then
        q=r:where("deviceId",1):requireIndex():select("id"):take(20)
    elseif op=="page_after" then
        q=r:orderByDescending("stamp"):thenByDescending("id"):select("id")
        if stats then q=stats(q) end
        local first=q:page(10)
        local second=q:after(first.next):page(10)
        local out=first.rows
        for _,id in ipairs(second.rows) do out[#out+1]=id end
        return out,second.stats
    elseif op=="device_index" then
        q=r:where("deviceId",1):orderBy("id"):take(20):select("id")
    elseif op=="device_callback" then
        q=r:where(function(v) return v.deviceId==1 end):orderBy("id"):take(20):select("id")
    elseif op=="alert_devices" then
        q=d:where("id",a:where("open",true),"deviceId"):orderBy("id"):take(20):select("id")
    else error("unknown telemetry operation "..tostring(op)) end
    if stats then q=stats(q) end
    local out={}
    local _,s=q:each(function(id) out[#out+1]=id end)
    return out,s
end
