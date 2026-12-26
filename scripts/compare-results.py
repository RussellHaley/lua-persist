"""Verify sample counts and generate the comparison tables from raw trials."""
import csv,statistics
from pathlib import Path
out=Path('build/compare')
def read(p):
    with p.open() as f:return list(csv.DictReader(f))
def table(name,header,rows):
    lines=['#table(columns:(1fr,'+'auto,'*(len(header)-1)+'),inset:3pt,']
    for row in [header]+rows:lines.append(','.join('['+str(x)+']' for x in row)+',')
    Path('docs/compare-'+name+'.typ').write_text('\n'.join(lines+[')','']))
def med(rows,key,scale=1,digits=1):
    if not rows or not rows[0][key]:return '–'
    return f'{statistics.median(int(r[key]) for r in rows)/scale:.{digits}f}'
labels=dict(c='C SQL',lua='Lua SQL',sqlite='LP SQLite',lmdb='LP LMDB',compact='Tree',lz4='LZ4',aes='LZ4 + AES')
for phase in ['compare','bulk']:
    data=read(Path('build/seven',phase+'.csv'))
    assert len(data)==490
    stats=[]
    for e,name in labels.items():
        rows=[r for r in data if r['engine']==e]
        def op(n):return [r for r in rows if r['operation']==n]
        assert len({r['order'] for r in op('messages')})==7
        totals=[sum(int(r['total_ns']) for r in rows if int(r['trial'])==i) for i in range(1,8)]
        stats.append([name,f'{statistics.median(totals)/1e6:.1f}',*[med(op(k),'p50_ns',1000,2) for k in ['messages','get','phone','latest20','update']],med(rows,'file_bytes',1024)])
    table(phase,['Path','Total ms','Put 25','Get','Phone','Last 20','Edit','File'],stats)
    if phase=='bulk':
        table('memory',['Path','Lua KiB','SQL KiB','RSS MiB','Dirty pages','Transform KiB'],[
            [name,*[med([r for r in data if r['engine']==e],k,s,d) for k,s,d in [('lua_bytes',1024,1),('sqlite_bytes',1024,1),('rss_bytes',1048576,2),('tree_dirty_pages',1,0),('workspace',1024,1)]]] for e,name in labels.items()])
data=read(out/'trials.csv')
assert len(data)==1424
groups={}
for r in data:
    key=tuple(r[k] for k in ('pattern','backend','codec','mode','policy','phase'))
    groups.setdefault(key,[]).append(r)
for key,rows in groups.items():
    assert len(rows)==8 and len(set(r['trial'] for r in rows))==8
    assert all(int(r['count'])==60 for r in rows) if key[-1]=='delete' else all(int(r['count'])>=1 for r in rows)
def pair(pattern,b,mode='plain',policy='both',codec='compact'):
    args=pattern,b,codec,mode,policy
    return groups[args+('delete',)],groups.get(args+('idle',),[])
def total(a,b,key,scale):
    if not a[0][key]:return '–'
    vals=[sum(int(r[key]) for r in a+b if int(r['trial'])==i) for i in range(1,9)]
    return f'{statistics.median(vals)/scale:.1f}'
def row(label,a,b):
    return [label,med(a,'initial',1024),med(a,'file',1024),med(b,'file',1024),med(a,'total_ns',1e6,2),
            med(b,'total_ns',1e6,2),total(a,b,'written',1024),med(a,'rss',1048576,2)]
modes=['plain','mapped','pack','prefix','lz4','zstd','aes','lz4+aes','zstd+aes']
def tree(pattern,m,policy='both'):
    return pair(pattern,'mapped','plain',policy) if m=='mapped' else pair(pattern,'tree',m,policy)
for pattern in ['purge','scattered']:
    cases=[]
    for b in ['c','lua','sqlite']:
        for policy in ['base','vacuum']:
            cases.append((labels[b]+(' + inc' if policy=='vacuum' else ''),*pair(pattern,b,policy=policy)))
    cases.append(('LP LMDB',*pair(pattern,'lmdb',policy='copy')))
    for m in modes:cases.append((m.upper(),*tree(pattern,m)))
    table(pattern,['Path','Seed','Delete','Final','Del ms','Idle ms','I/O','RSS'],[row(*case) for case in cases])
    table(pattern+'-mem',['Path','Lua D','Lua I','SQL D','SQL I','Tree D','Tree I'],[
        [label,*[med(g,k,1024) if g and int(g[0][k]) else '–' for k in ['lua_peak','sql_peak','tree_peak'] for g in [a,b]]] for label,a,b in cases])
    table(pattern+'-policies',['Format','Off','Merge','Idle','Both','Idle ms','Both ms'],[
        [m.upper(),*[med(z or a,'file',1024) for a,z in [tree(pattern,m,p) for p in ['base','merge','idle','both']]],
         *[total(*tree(pattern,m,p),'total_ns',1e6) for p in ['idle','both']]] for m in modes])
    table(pattern+'-codecs',['Path','Seed','Delete','Final','Del ms','Idle ms','I/O','RSS'],[
        row(b+' / '+codec,*pair(pattern,b,policy=policy,codec=codec))
        for b,policy in [('sqlite','vacuum'),('lmdb','copy'),('tree','both')] for codec in ['classic','legacy','msgpack','cbor','compact']])
