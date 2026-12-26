"""Generate report tables only from complete matched groups."""
from statistics import median
from pathlib import Path
import csv
base=Path('build/cost')
labels={'rc1':'RC1','dense':'Index','badge':'Count','both':'Both'}
sets={v:list(csv.DictReader((base/(v+'.csv')).open())) for v in labels}
groups=[('plain',1000,'1k'),('plain',100000,'100k'),('lz4',100000,'LZ4 100k')]
def table(cols):
    return ['#table(columns: (1.25fr,'+'auto,'*(len(cols)-1)+'), inset: 3pt,','['+'],['.join(cols)+'],']
load=table(['Trial','MB sent','× data','MiB file','Load s','Dirty KiB','Lua KiB','RSS MiB'])
reads=table(['Trial','Page µs','Count µs','p95 µs','Lua KiB','Misses','Notify µs'])
updates=table(['Trial','100 flips KiB','Median µs','p95 µs','Lua KiB'])
def add(t,*args): t.append('['+'],['.join(args)+'],')
for mode,n,tag in groups:
    for v,label in labels.items():
        rows=[r for r in sets[v] if r['mode']==mode and int(r['rows'])==n]
        assert len(rows)==12
        def value(field,op='inbox'):
            selected=[r for r in rows if r['op']==op]
            assert sorted(r['trial'] for r in selected)==['1','2','3']
            return median(int(r[field]) for r in selected)
        assert all(int(r['syncs'])==n//20+2 and int(r['first_id'])==(685 if n==1000 else 98425) for r in rows)
        trial=tag+' '+label
        add(load,trial,f"{value('bytes')/1e6:.2f}",f"{value('bytes')/(21*n):.1f}",f"{value('file')/2**20:.2f}",f"{value('load_ns')/1e9:.3f}",str(value('dirty_pages')*4),f"{value('load_lua')/1024:.0f}",f"{value('rss')/2**20:.2f}")
        def us(op,field='median_ns'):return f"{value(field,op)/1000:,.2f}"
        add(reads,trial,us('inbox'),us('count'),us('count','p95_ns'),f"{value('phase_lua','count')/1024:.0f}",str(value('reads','count')),us('notify'))
        add(updates,trial,f"{value('toggle_bytes')/1024:.1f}",us('toggle'),us('toggle','p95_ns'),f"{value('phase_lua','toggle')/1024:.0f}")
for typ,lines in [('load',load),('reads',reads),('updates',updates)]:
    Path('docs/cost-'+typ+'.typ').write_text('\n'.join(lines+[')','']))
