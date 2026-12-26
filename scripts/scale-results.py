"""Reduce raw scale trials into CSV summaries and Typst tables."""
from pathlib import Path
from statistics import median
import csv
out=Path('build/scale')
def read(name):
    return list(csv.DictReader((out/(name+'.csv')).open()))
def save(name,rows):
    with (out/(name+'.csv')).open('w') as f:
        w=csv.DictWriter(f,fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
def table(rows,labels,keys):
    text='#table(columns:(1.4fr,'+'1fr,'*(len(labels)-1)+'),inset:3pt,\n'
    for line in [labels]+[[r[k] for k in keys] for r in rows]:
        text+=''.join('['+(f'{x:,.2f}' if isinstance(x,float) else str(x))+'],' for x in line)+'\n'
    return text+')\n'
def med(rows,k):return median(int(r[k]) for r in rows)
def memory(rows):
    return dict(native=med(rows,'native_peak')/1024,lua=med(rows,'lua_peak')/1024,rss=med(rows,'rss')/2**20)
data=read('mixed')
assert len(data)==135
sizes={line.split()[0]:int(line.split()[1]) for line in (out/'mixed.log').read_text().splitlines()[:3]}
mixed=[]
for mode in ['original','classic','large']:
    g=[r for r in data if r['format']==mode]
    total=[]
    for i in range(1,10):
        trial=[r for r in g if int(r['trial'])==i]
        assert sorted(r['phase'] for r in trial)==['first','repeat','return','uniform','update']
        total.append(sum(int(r['total_ns']) for r in trial)/1e6)
    ms=median(total)
    if not mixed:baseline=ms
    row=dict(mode=mode,ms=ms,delta=100*(ms/baseline-1),seed=sizes[mode]/1024,**memory([r for r in g if r['phase']=='update']))
    for op in ['first','repeat','uniform','return','update']:
        for field in ['p50','p95']:
            row[op+'_'+field]=med([r for r in g if r['phase']==op],field+'_ns')/1000
    mixed.append(row)
save('mixed-summary',mixed)
text='= Matched 100,000-message workload\nTime in milliseconds. Positive deltas mean more time than the original encrypted build. Seed file, native and Lua peaks in KiB. RSS in MiB.\n'
text+=table(mixed,['Format','Time','Delta %','Seed','Native','Lua','RSS'],['mode','ms','delta','seed','native','lua','rss'])
text+='Median p50 in microseconds. Update is one committed edit.\n'+table(mixed,['Format','First','Repeat','Wide','Return','Update'],['mode']+[x+'_p50' for x in ['first','repeat','uniform','return','update']])
dense=read('dense')
scales=[]
for mode,n in dict.fromkeys((r['format'],int(r['rows'])) for r in dense):
    g=[r for r in dense if r['format']==mode and int(r['rows'])==n and 1<=int(r['trial'])<=5]
    assert len(g)==20
    def phase(name):return [r for r in g if r['phase']==name]
    row=dict(mode=mode,rows=n,label='Base 3.6k' if mode=='base' else '16 pages' if mode=='new16' else f'{n:,}',
             mib=med(g,'file')/2**20,open_ms=med(phase('open'),'total_ns')/1e6,
             open_reads=med(phase('open'),'reads'),**memory(phase('repeat')))
    for op in ['recent','wide','repeat']:
        for field in ['p50','p95']:row[op+'_'+field]=med(phase(op),field+'_ns')/1000
    scales.append(row)
save('dense-summary',scales)
text+='== Dense payloads\nEach row contains 1500 payload bytes. Base is the original engine. The final line repeats the largest test with the default 16-page ceiling. Open time includes loading the root. Wide p50 and p95 in microseconds.\n'
text+=table(scales,['Rows','File MiB','Open ms','Reads','Wide p50','Wide p95'],['label','mib','open_ms','open_reads','wide_p50','wide_p95'])
text+='After the read workload. Native and Lua peaks in KiB. RSS in MiB. Recent and repeat p50 in microseconds.\n'
text+=table(scales,['Rows','Native','Lua','RSS','Recent','Repeat'],['label','native','lua','rss','recent_p50','repeat_p50'])
Path('docs/scale-tables.typ').write_text(text)
print('\n'.join(s for s in text.splitlines() if s.startswith('[') and not s.startswith(('[Rows]','[Format]'))))
