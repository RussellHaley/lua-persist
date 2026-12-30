return function(c,op,n,stats)
    local e,a,r,k=c.events,c.attendees,c.reminders,c.calendars
    local q
    if op=="overlap" then
        local lo=math.max(1,n//32)
        q=e:between("startAt",0,lo+8):where("cancelled",false)
            :where(function(v) return v.endAt>=lo end)
            :orderByDescending("startAt"):thenByDescending("id"):take(20):select("id")
    elseif op=="without_reminder" then
        q=e:whereNot("id",r,"eventId"):orderBy("id"):take(20):select("id")
    elseif op=="enabled_events" then
        q=e:where("calendarId",k:where("enabled",true)):orderBy("id"):take(20):select("id")
    elseif op=="calendar_index" then
        q=e:where("calendarId",13):orderBy("startAt"):thenBy("id"):take(20):select("id")
    elseif op=="calendar_callback" then
        q=e:where(function(v) return v.calendarId==13 end):orderBy("startAt"):thenBy("id"):take(20):select("id")
    elseif op=="page_after" then
        q=e:orderByDescending("startAt"):thenByDescending("id"):select("id")
        if stats then q=stats(q) end
        local first=q:page(10)
        local second=q:after(first.next):page(10)
        local out=first.rows
        for _,id in ipairs(second.rows) do out[#out+1]=id end
        return out,second.stats
    elseif op=="accepted_join" then
        q=a:where("accepted",true):orderBy("id"):join(e:where("cancelled",false),"eventId")
            :select(function(v,event) return {v.id,event.id} end):take(20)
        if stats then q=stats(q) end
        local out={}
        local _,s=q:each(function(pair) out[#out+1]=pair[1]; out[#out+1]=pair[2] end)
        return out,s
    elseif op=="body_length" then
        local target=257*17+257%5
        local total=#e:get(target).body
        c.eventParts:where("eventId",target):each(function(v) total=total+#v.body end)
        return {total} ,nil
    elseif op=="due_reminders" then
        local hi=math.max(1,n//32)+8
        q=r:between("dueAt",-5,hi):where("sent",false):orderBy("dueAt"):thenBy("id"):take(20):select("id")
    else error("unknown organizer operation "..tostring(op)) end
    if stats then q=stats(q) end
    local out={}
    local _,s=q:each(function(id) out[#out+1]=id end)
    return out,s
end
