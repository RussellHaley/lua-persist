"""Summarize individual-stage and feature trials, keeping latency and memory separate."""
from pathlib import Path
from statistics import median,quantiles
import csv
out=Path('build/handoff')
def read(name):
    return list(csv.DictReader((out/(name+'.csv')).open()))
raw=read('bench')
features=read('features')
assert len(raw)==250 and len(features)==64
def mem(group):
    return dict(rss_mib=median(int(r['rss']) for r in group)/1048576,
        lua_kib=median(int(r['lua_peak']) for r in group)/1024,
        native_kib=median(int(r['native_peak']) for r in group)/1024)
def write(name,rows):
    with (out/name).open('w') as f:
        w=csv.DictWriter(f,fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
def table(rows,head,fields):
    lines=[head]
    for row in rows:
        lines.append([f'{row[k]:.3f}' if isinstance(row[k],float) else str(row[k]) for k in fields])
    return '#table(columns:(1.35fr,'+'1fr,'*(len(head)-1)+'),inset:3pt,\n'+''.join(''.join('['+v+'],' for v in line)+'\n' for line in lines)+')\n'
stages=['base','h09','h10','h11','h12']
rows=[]
for stage in stages:
    group=[r for r in raw if r['stage']==stage]
    totals=[]
    for i in range(1,11):
        g=[r for r in group if int(r['trial'])==i]
        assert sorted(r['phase'] for r in g)==['first','repeat','return','uniform','update']
        totals.append(sum(int(r['total_ns']) for r in g)/1e6)
    ms=median(totals)
    if not rows:base=prev=ms
    q=quantiles(totals,n=4,method='inclusive')
    row=dict(stage=stage,ms=ms,q1=q[0],q3=q[2],delta=100*(ms/base-1),step=100*(ms/prev-1),
             **mem([r for r in group if r['phase']=='update']))
    prev=ms
    for phase in ['first','repeat','uniform','return','update']:
        for m in ['p50','p95']:
            row[phase+'_'+m]=median(int(r[m+'_ns']) for r in group if r['phase']==phase)/1000
    rows.append(row)
write('summary.csv',rows)
doc=table(rows,['Stage','ms','Q1','Q3','Base %','Step %'],['stage','ms','q1','q3','delta','step'])
doc+='Peak memory. RSS in MiB, Lua and native in KiB. Repeat and wide columns show median p50 get latency in microseconds.\n'
doc+=table(rows,['Stage','RSS','Lua','Native','Repeat','Wide'],['stage','rss_mib','lua_kib','native_kib','repeat_p50','uniform_p50'])
extra=[]
for stage,task in dict.fromkeys((r['stage'],r['task']) for r in features):
    g=[r for r in features if (r['stage'],r['task'])==(stage,task)]
    assert len(g)==8 and len(set(r['trial'] for r in g))==8
    extra.append(dict(stage=stage,task=task,p50=median(int(r['p50_ns']) for r in g)/1000,
                  p95=median(int(r['p95_ns']) for r in g)/1000,**mem(g)))
write('feature-summary.csv',extra)
doc+='== Isolated calls\nMicroseconds per call. Memory includes the process and open owner for this short fixture.\n'
doc+=table(extra,['Operation','Stage','p50','p95','RSS','Lua','Native'],['task','stage','p50','p95','rss_mib','lua_kib','native_kib'])
Path('docs/handoff-tables.typ').write_text(doc)
print(doc)
