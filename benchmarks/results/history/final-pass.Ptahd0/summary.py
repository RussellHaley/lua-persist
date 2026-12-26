import csv,statistics as st
from pathlib import Path
root=Path('build/final-pass.Ptahd0')
a,b=[list(csv.DictReader((root/(f+'.csv')).open())) for f in ('close','mixed')]
def values(name):
    c=[r for r in a if r['build']==name]
    m=[r for r in b if r['build']==name]
    assert len(c)==30 and len(m)==150
    for i,r in enumerate(c):
        rows=m[i*5:i*5+5]
        assert all(x['trial']==r['trial'] for x in rows)
        r['total']=sum(int(x['ns']) for x in rows)/1e6
        r['random']=int(rows[2]['p50'])/1e3
        r['update']=int(rows[4]['p50'])/1e3
        for k in ('native_peak','written','syncs'):r[k]=int(rows[4][k])
        for k in ('post_ns','reopen_verify_ns','close_p50','close_p95','close_max'):r[k]=float(r[k])/1e3
        for k in ('rss','lua_peak','native_peak','logical','allocated','written'):r[k]=float(r[k])/1024
    return c
x,y,z=map(values,['before','ordinary','after'])
with (root/'summary.csv').open('w') as f:
    w=csv.writer(f)
    w.writerow(['metric','baseline','ordinary','checked','paired_delta_vs_ordinary'])
    for k in list(x[0])[2:]:
        row=[k]+[round(st.median(v[k] for v in r),3) for r in [x,y,z]]+[round(st.median(j[k]-i[k] for i,j in zip(y,z)),3)]
        print(*row)
        w.writerow(row)
for k in ['post_ns','close_p50','total']:
    print(k,[(min(v[k] for v in r),max(v[k] for v in r)) for r in [x,y,z]])
