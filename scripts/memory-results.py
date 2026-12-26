from pathlib import Path
from statistics import median
import csv
base=Path('build/memory')
data={}
for stage in list('0123456')+['solo'+str(i) for i in range(2,7)]:
    with (base/(stage+'.csv')).open() as f:
        rows=list(csv.DictReader(f))
        assert len(rows)==155*(7 if stage=='6' else 1)
        for r in rows:
            name=r['mode'] if stage=='6' else stage
            data.setdefault((name,r['workload'],r['op']),[]).append(r)
def m(stage,k,work='lz4',op='all',scale=1,places=0):
    rows=data[stage,work,op]
    assert len(rows)==5
    values=[int(r[k])/scale/(int(r['samples']) if k=='growth' else 1) for r in rows]
    return f'{median(values):.{places}f}'
def table(name,header,rows):
    lines=['#table(columns:(1fr,'+'auto,'*(len(header)-1)+'),inset:4pt,']
    for row in [header]+rows:
        lines.append(','.join('['+str(x)+']' for x in row)+',')
    Path('docs/memory-'+name+'.typ').write_text('\n'.join(lines+[')','']))
phases=['Baseline','Methods','Comparison','Coroutines','Queries','Snapshots','Collector']
stages=list('012345')+['gen']
solo=['0','1','solo2','solo3','solo4','solo5','solo6']
def stats(s):
    return [m(s,'growth',scale=1048576,places=2),m(s,'requests'),m(s,'peak',scale=1024,places=1),
            m(s,'retained',scale=1024,places=1),m(s,'cpu_ns',scale=1e6,places=2),m(s,'total_ns',scale=1e6,places=1)]
def cost(s,op,w='lz4'): return m(s,'growth',w,op)
for tag,group in [('steps',stages),('solo',solo)]:
    table(tag,['Pass','MiB','Requests','Peak','Kept','GC ms','Time ms'],[[label,*stats(s)] for label,s in zip(phases,group)])
    table(tag+'-cost',['Pass','Empty','Get','Phone','Update','Snapshot','8 shared'],[
        [label,cost(s,'empty','0'),cost(s,'get'),cost(s,'phone'),cost(s,'update'),cost(s,'snapshot','0'),cost(s,'observed','8')]
        for label,s in zip(phases,group)])
table('gc',['Policy','Peak','Steps','CPU ms','p95 µs','Max µs','Time ms'],[
    [s,m(s,'peak',scale=1024,places=1),m(s,'steps'),m(s,'cpu_ns',scale=1e6,places=2),m(s,'pause95_ns',scale=1000,places=2),
     m(s,'pause_max_ns',scale=1000,places=2),m(s,'total_ns',scale=1e6,places=1)]
    for s in ('default','inc','gen','smallgen','tight','lean','low')])
table('bins',['Stage','1–32','33–64','65–128','129–512','513+'],[
    [name,*[m(s,k) for k in ['b32','b64','b128','b512','bigger']]] for s,name in [('0','Baseline'),('5','Code only'),('gen','Final')]])
table('watch',['Observers','Before B','Final B','Before µs','Final µs','Kept KiB'],[
    [w if w!='8d' else '8 distinct',cost('0','observed',w),cost('gen','observed',w),
     *[m(s,'p50_ns',w,'observed',1000,1) for s in ['0','gen']],m('gen','retained',w,scale=1024,places=1)]
    for w in ['0','1','4','8','8d']])
table('sources',['Operation','Before KiB','Final KiB','Before µs','Final µs'],[
    [op,*[m(s,'growth',op=op,scale=1024,places=2) for s in ['0','gen']],
     *[m(s,'p50_ns',op=op,scale=1000,places=2) for s in ['0','gen']]]
    for op in ['contacts','messages','jobs','get','phone','latest20','peers20','update','enqueue','react']])
