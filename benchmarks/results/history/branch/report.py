import statistics as st,csv
from pathlib import Path
out=Path('build/ram32')
rows=list(csv.DictReader((out/'locality.csv').open()))
assert len(rows)==18*3*5
with Path('build/branch/locality-summary.csv').open('w') as f:
    w=csv.writer(f)
    w.writerow('build phase total_ms p50_us p95_us loads'.split())
    for label in ['scrub','both','read']:
        for phase in ['warm','skew','spread','switch','steady']:
            items=[r for r in rows if r['build']==label and r['phase']==phase]
            measures=[st.median(int(x[k]) for x in items)/d for k,d in zip(['total_ns','p50','p95','reads'],[1e6,1e3,1e3,1])]
            w.writerow([label,phase,*measures])
a=list(csv.DictReader((out/'mixed.csv').open()))
for op in ['random','uniform','index','update']:
    groups=[[r for r in a if r['phase']==op and r['variant']==v] for v in ('both','read')]
    assert all(len(g)==24 for g in groups)
    for metric in ['p50','total_ns']:
        dif=[(1-int(y[metric])/int(x[metric]))*100 for x,y in zip(*groups)]
        print(op,metric,'paired %',round(st.median(dif),2),'faster trials',sum(v>0 for v in dif))
