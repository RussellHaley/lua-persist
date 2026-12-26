"""Reduce the rotated cache study and generate Typst tables."""
import csv,statistics as st
from pathlib import Path
base=Path('build/cache')
data=list(csv.DictReader((base/'study.csv').open()))
labels=['Original','Allocator','Callbacks','Fixed 16','64','256','512','1024','2048']
keys=list(dict.fromkeys((r['variant'],r['limit']) for r in data))
assert len(keys)==len(labels)
phases=['first','repeat','uniform','return','update']
rows=[]
for label,(variant,limit) in zip(labels,keys):
    group=[r for r in data if (r['variant'],r['limit'])==(variant,limit)]
    def series(name,phase=None):
        return [int(r[name]) for r in group if not phase or r['phase']==phase]
    def totals(ops):
        totals=[]
        for trial in range(1,10):
            sub=[r for r in group if int(r['trial'])==trial and r['phase'] in ops]
            assert sorted(r['phase'] for r in sub)==sorted(ops)
            totals.append(sum(int(r['total_ns']) for r in sub)/1e6)
        return totals
    runs=totals(phases)
    if not rows: ref=runs
    q=st.quantiles(runs,n=4,method='inclusive')
    row=dict(path=label,ms=st.median(runs),delta=100*(st.median(runs)/st.median(ref)-1),
        q1=q[0],q3=q[2],reads_ms=st.median(totals(phases[:4])),
        rss_mib=st.median(series('rss','update'))/2**20,lua_kib=st.median(series('lua_peak','update'))/1024,
        native_kib=st.median(series('native_peak','update'))/1024 or None,
        cache_kib=st.median(series('cache_bytes','update'))/1024 or None,
        pages=st.median(series('pages','update')))
    for phase in phases:
        for metric in ['p50_ns','p95_ns','reads','hits','pages']:
            v=st.median(series(metric,phase))
            if metric=='hits' and variant!='current':v=None
            row[phase+'_'+metric]=v
    rows.append(row)
    print(label,*[str(round(v,2)) if v is not None else '-' for v in list(row.values())[1:11]],row['repeat_p50_ns'],row['uniform_p50_ns'],row['update_p50_ns'],row['repeat_reads'])
with (base/'summary.csv').open('w') as f:
    w=csv.DictWriter(f,fieldnames=rows[0])
    w.writeheader()
    w.writerows(rows)
def table(head,cols):
    body='#table(columns: (1.4fr,'+'1fr,'*len(cols)+'),inset: 4pt,\n'
    body+=','.join('['+h+']' for h in ['Build']+head)+',\n'
    for row in rows:
        vals=[row['path']]
        for k in cols:
            v=row[k]
            if v is None: val='—'
            elif k.endswith('_ns'):val=f'{v/1000:.3f}'
            elif k=='delta':val=f'{v:+.1f}%'
            elif isinstance(v,int):val=str(v)
            else:val=f'{v:.2f}'
            vals.append(val)
        body+=','.join('['+v+']' for v in vals)+',\n'
    return body+')\n'
Path('docs/cache-tables.typ').write_text(
    '= Time and memory\nMedian elapsed time and interquartile range in milliseconds. Delta compares elapsed time with the original encrypted engine. Read time covers the four read phases.\n'+
    table(['Total','Delta','Q1','Q3','Reads'],['ms','delta','q1','q3','reads_ms'])+
    'Peak RSS in MiB. All other sizes in KiB. Native includes cache memory. Pages and cache size are end-of-workload values before pressure relief.\n'+
    table(['RSS','Lua','Native','Cache','Pages'],['rss_mib','lua_kib','native_kib','cache_kib','pages'])+
    '#pagebreak()\n= Latency and storage reads\nMedian p50 per operation in microseconds.\n'+
    table(['First','Repeat','Wide','Return','Update'],[p+'_p50_ns' for p in phases])+
    'Median p95 per operation in microseconds.\n'+table(['First','Repeat','Wide','Return','Update'],[p+'_p95_ns' for p in phases])+
    'Read requests reaching the storage layer, including reads during writes.\n'+table(['First','Repeat','Wide','Return','Update'],[p+'_reads' for p in phases]))
