"""Deterministic telemetry fixtures and independent query oracles."""
def build(n):
    count=max(1,n//10)
    locations=[(i,"zone"+str(i%7)) for i in range(1,max(2,n//100)+1)]
    devices=[(i,1+(i*7)%len(locations), i%9!=0) for i in range(1,count+1)]
    readings=[]
    for i in range(1,n+1):
        device=1+(i*37)%count
        stamp=(i//4)%max(10,n//16)
        if device%4==0: stamp%=max(1,n//64)
        value= -1000000 if i%97==0 else 1000000 if i%101==0 else (i*53)%401-200
        readings.append((i,device,stamp,value,i%13==0))
    alerts=[(i,1+(i*31)%count, i%5, i%11==0) for i in range(1,max(1,n//12)+1)]
    tables={
      "locations":({"zone":"bytes"},["zone"],locations),
      "devices":({"locationId":"integer","enabled":"boolean"},["locationId","enabled"],devices),
      "readings":({"deviceId":"integer","stamp":"integer","value":"integer","abnormal":"boolean"},
                  ["deviceId","stamp","value","abnormal",("deviceStamp","deviceId","stamp")],readings),
      "alerts":({"deviceId":"integer","severity":"integer","open":"boolean"},["deviceId","open", ("deviceOpen","deviceId","open")],alerts)
    }
    cases={}
    def add(name,sql,expected): cases[name]=(sql,expected)
    latest=sorted(readings,key=lambda r:(r[2],r[0]),reverse=True)
    add("latest_abnormal","SELECT id FROM readings WHERE abnormal=1 ORDER BY stamp DESC,id DESC LIMIT 20",
        [r[0] for r in latest if r[4]][:20])
    add("negative_extremes","SELECT id FROM readings WHERE value = -1000000 ORDER BY id LIMIT 20",
        [r[0] for r in readings if r[3]==-1000000][:20])
    vals=[r[3] for r in readings if r[1]==1]
    add("device_summary","SELECT sum(value),min(value),max(value),count(*) FROM readings WHERE deviceId=1",
        [sum(vals),min(vals),max(vals),len(vals)] if vals else [0,0,0,0])
    active={r[1] for r in readings if r[2]>=max(1,n//32)}
    add("stopped","SELECT id FROM devices WHERE enabled=1 AND id NOT IN (SELECT deviceId FROM readings WHERE stamp >= %d) ORDER BY id LIMIT 20"%max(1,n//32),
        [d[0] for d in devices if d[2] and d[0] not in active][:20])
    lo=n//64
    hi=lo+12
    add("window","SELECT id FROM readings WHERE stamp BETWEEN %d AND %d ORDER BY stamp DESC,id DESC LIMIT 20"%(lo,hi),
        [r[0] for r in latest if lo<=r[2]<=hi][:20])
    add("page_after","SELECT id FROM readings ORDER BY stamp DESC,id DESC LIMIT 20",
        [r[0] for r in latest[:20]])
    ids=[r[0] for r in readings if r[1]==1][:20]
    sql="SELECT id FROM readings WHERE deviceId=1 ORDER BY id LIMIT 20"
    add("device_index",sql,ids)
    add("device_callback",sql,ids)
    add("device_seek",sql,ids)
    cases["bounded_window"]=cases["window"]
    open_devices={a[1] for a in alerts if a[3]}
    add("alert_devices","SELECT id FROM devices WHERE id IN (SELECT deviceId FROM alerts WHERE open=1) ORDER BY id LIMIT 20",
        [d[0] for d in devices if d[0] in open_devices][:20])
    return tables,cases
