"""Render the three independent fresh-profile trials for each register entry."""
from statistics import median
from pathlib import Path
out=Path('build/rc3')
def load(h,*args):
    rows=[s.split() for s in (out/(h+'.tsv')).read_text().splitlines()]
    data=[r[2+len(args):] for r in rows if r[2:2+len(args)]==list(args)]
    def values(key,idx,kind=None):
        v=[int(r[idx]) for r in data if r[0]==key and (not kind or r[1]==kind)]
        assert len(v)==3,(h,key,kind,v)
        return v
    return values
def table(header):
    return ['#table(columns: (1fr,'+'auto,'*(len(header)-1)+'), inset: 3pt,','['+'],['.join(header)+'],']
def add(t,*row): t.append('['+'],['.join(map(str,row))+'],')
def save(name,t): Path('docs/rc3-'+name+'.typ').write_text('\n'.join(t+[')','']))
def us(n):return f'{n/1000:,.1f}'
def kib(n):return f'{n/1024:,.0f}'
def mib(n):return f'{n/2**20:.2f}'
def time(v,op,j=4):return us(median(v('TIME',j,op)))
t=table(['Fixture','Median µs','Lua KiB','LMDB KiB','RSS MiB'])
for h,label,op,idx in [('map','01 · 1 MiB',None,3),('map','01 · 16 MiB',None,3),
    ('failure','02 · Fault matrix',None,1),('policy','03 · Scoped page','scoped',0),
    ('cursor','04 · Exact cursor','exact',0),('stats','05 · Subscribe','subscribe',0),
    ('stats','05 · Refresh','refresh',0),('focus','06 · Restore ID','restore',0),
    ('generation','07 · Copy + verify',None,1)]:
    v=load(h,*([str(1048576 if label=='01 · 1 MiB' else 16777216)] if h=='map' else []))
    add(t,label,time(v,op) if op else us(median(v('PASS',idx))),kib(median(v('MEM',2))),kib(median(v('NATIVE',3))),mib(median(v('MEM',1))))
save('isolated',t)
ops=table(['Operation','10k narrow','10k cover','100k narrow','100k cover'])
stores=table(['Store','B / arrival','Growth KiB','File MiB','Copy s','Stage MiB'])
mem=table(['Store','Lua KiB','Write KiB','Scratch B','LMDB KiB','RSS MiB'])
cases=[]
for n in ('10000','100000'):
    for layout in ('narrow','cover'):
        v=load('work',n,layout)
        cases.append(v)
        label=n[:-3]+'k '+layout
        add(stores,label,f"{median(v('WRITE',1))/100:,.0f}",kib(median(v('WRITE',2))),mib(median(v('PASS',2))),f"{median(v('PASS',1))/1e9:.3f}",mib(median(v('PASS',3))))
        add(mem,label,kib(median(v('MEM',2))),kib(median(v('WRITE',3))),median(v('WRITE',4)),kib(median(v('PASS',4))),mib(median(v('MEM',1))))
for op in ('write','queue_to_callback','dispatch','first','middle','last','empty','sparse','blocked','redacted'):
    add(ops,op.replace('queue_to_callback','callback'),*[' / '.join([time(v,op),time(v,op,5),us(max(v('TIME',6,op)))]) for v in cases])
save('latency',ops)
save('writes',stores)
save('memory',mem)
