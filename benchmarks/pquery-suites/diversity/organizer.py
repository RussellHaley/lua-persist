"""Deterministic calendar fixture with sparse keys and varied text sizes."""
import random
import string

def build(n):
    count=max(2,n//20)
    calendars=[(i*13, i%5!=0) for i in range(1,count+1)]
    events=[]
    attendees=[]
    reminders=[]
    parts=[]
    rng=random.Random(619)
    alphabet=string.ascii_letters+string.digits
    for i in range(1,n+1):
        eid=i*17+i%5
        start=(i//3)%max(10,n//8)
        size=4096 if i%257==0 else 16*(1+i%16)
        body=("meeting "*(size//8+1))[:size] if i%3 else "".join(rng.choices(alphabet,k=size))
        if size==4096:
            parts.extend((eid*4+j,eid,j,body[j*1024:(j+1)*1024]) for j in range(1,4))
        events.append((eid,calendars[(i*7)%count][0],start,start+1+i%37,i%19==0,body[:1024]))
        if i%4:
            attendees.append((i*23,eid,1+i%71,i%7!=0))
        if i%5:
            reminders.append((i*29,eid,start-5,i%3==0))
    tables={
      "calendars":({"enabled":"boolean"},["enabled"],calendars),
      "events":({"calendarId":"integer","startAt":"integer","endAt":"integer","cancelled":"boolean","body":"bytes"},
                ["calendarId","startAt","cancelled",("calendarStart","calendarId","startAt")],events),
      "attendees":({"eventId":"integer","personId":"integer","accepted":"boolean"},["eventId","personId","accepted"],attendees),
      "reminders":({"eventId":"integer","dueAt":"integer","sent":"boolean"},["eventId","dueAt","sent"],reminders),
      "eventParts":({"eventId":"integer","part":"integer","body":"bytes"},["eventId",("eventPart","eventId","part")],parts)
    }
    cases={}
    def add(name,sql,out): cases[name]=(sql,out)
    lo=max(1,n//32)
    hi=lo+8
    ordered=sorted(events,key=lambda r:(r[2],r[0]),reverse=True)
    add("overlap","SELECT id FROM events WHERE startAt <= %d AND endAt >= %d AND cancelled=0 ORDER BY startAt DESC,id DESC LIMIT 20"%(hi,lo),
        [r[0] for r in ordered if r[2]<=hi and r[3]>=lo and not r[4]][:20])
    reminded={r[1] for r in reminders}
    add("without_reminder","SELECT id FROM events WHERE id NOT IN (SELECT eventId FROM reminders) ORDER BY id LIMIT 20",
        [r[0] for r in events if r[0] not in reminded][:20])
    enabled={r[0] for r in calendars if r[1]}
    add("enabled_events","SELECT id FROM events WHERE calendarId IN (SELECT id FROM calendars WHERE enabled=1) ORDER BY id LIMIT 20",
        [r[0] for r in events if r[1] in enabled][:20])
    first=calendars[0][0]
    sql="SELECT id FROM events WHERE calendarId=%d ORDER BY startAt,id LIMIT 20"%first
    ids=[r[0] for r in sorted(events,key=lambda r:(r[2],r[0])) if r[1]==first][:20]
    add("calendar_index",sql,ids)
    add("calendar_callback",sql,ids)
    add("page_after","SELECT id FROM events ORDER BY startAt DESC,id DESC LIMIT 20",
        [r[0] for r in ordered[:20]])
    byid={r[0]:r for r in events}
    pairs=[(a[0],a[1]) for a in attendees if a[3] and not byid[a[1]][4]][:20]
    add("accepted_join","SELECT a.id,e.id FROM attendees a JOIN events e ON e.id=a.eventId WHERE a.accepted=1 AND e.cancelled=0 ORDER BY a.id LIMIT 20",
        [v for pair in pairs for v in pair])
    due=[r[0] for r in sorted(reminders,key=lambda r:(r[2],r[0])) if not r[3] and r[2]<=hi][:20]
    add("due_reminders","SELECT id FROM reminders WHERE sent=0 AND dueAt <= %d ORDER BY dueAt,id LIMIT 20"%hi,due)
    target=257*17+257%5
    add("body_length","SELECT length(body)+(SELECT coalesce(sum(length(body)),0) FROM eventParts WHERE eventId=%d) FROM events WHERE id=%d"%(target,target),[4096])
    return tables,cases
