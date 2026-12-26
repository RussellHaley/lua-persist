from pathlib import Path
import csv,statistics
out=Path('build/footprint')
data={}
labels={'0':'Baseline','1':'Bulk','native':'Staging','journal':'Journal','modules':'Modules',
    '2':'+ staging','3':'+ journal','source':'+ lazy load','4':'+ stripped','current':'Final source',
    'release':'Final stripped','trim':'With trimming'}
def table(name,header,rows):
    lines=['#table(columns:(1fr,'+'auto,'*(len(header)-1)+'),inset:4pt,']
    for row in [header]+rows:
        lines.append(','.join('['+str(x)+']' for x in row)+',')
    Path('docs/footprint-'+name+'.typ').write_text('\n'.join(lines+[')','']))
for rev in labels:
    with (out/rev/'runner.csv').open() as f: rows=list(csv.DictReader(f))
    assert len(rows)==55
    for r in rows:data.setdefault((rev,r['op']),[]).append(r)
def m(rev,key,scale=1,places=1,op='all'):
    rows=data[rev,op]
    assert len(rows)==5
    return f"{statistics.median(int(r[key])/scale/(int(r['samples']) if key=='growth' else 1) for r in rows):.{places}f}"
def stats(r):
    return [labels[r],m(r,'growth',1048576,2),m(r,'requests',1,0),m(r,'peak',1024),
            m(r,'retained',1024),m(r,'cpu_ns',1e6,2),m(r,'total_ns',1e6)]
solo=['0','1','native','journal','modules']
steps=['0','1','2','3','source','4','current','release','trim']
for name,group in [('solo',solo),('steps',steps)]:
    table(name,['Variant','MiB','Requests','Peak','Kept','GC ms','Time ms'],[stats(r) for r in group])
table('batches',['Variant','Msg KiB','Jobs KiB','Msg µs','Jobs µs','File KiB','RSS MiB'],[
    [labels[r],*[m(r,'growth',1024,2,o) for o in ['messages','jobs']],
    *[m(r,'p50_ns',1000,1,o) for o in ['messages','jobs']],m(r,'file',1024),m(r,'rss',1048576,2)]
    for r in solo+['current','release','trim']])
groups={'Runtime':['VM and libraries'],'Benchmark':['Harness'],'Fixture':['Fixture'],
    'Open and workload':['Open and workload'],'Core':['persist'],'Query':['persist.query'],
    'Observation':['persist.observe'],'Journal and compact intent':['persist.journal','persist.intent'],
    'Legacy and record editing':['persist.compat','persist.record'],'Encoding and schema':['persist.codec','persist.packed'],
    'Native binding':['persist.providers.native','lp_native']}
owners={}
for rev in ['0','current','release']:
    with (out/rev/'tag.csv').open() as f: rows=list(csv.DictReader(f))
    assert set(r['origin'] for r in rows)<=set(sum(groups.values(),[]))
    def avg(names):return sum(int(r['bytes']) for r in rows if r['origin'] in names)/5120
    for name,names in groups.items():owners.setdefault(name,[]).append(avg(names))
    owners.setdefault('LuaPersist subtotal',[]).append(avg(sum(list(groups.values())[4:],[])))
    owners.setdefault('Total',[]).append(avg(sum(groups.values(),[])))
table('owners',['Origin','Baseline','Final source','Final stripped'],[[n,*[f'{x:.2f}' for x in a]] for n,a in owners.items()])
