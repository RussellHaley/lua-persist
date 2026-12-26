"""Regenerate measured Typst tables. Each trial has one row per operation."""
from pathlib import Path
import csv,statistics
out=Path('build/seven')
cases=dict(c='C SQL',lua='Lua SQL',sqlite='LP SQLite',lmdb='LP LMDB',compact='Tree',lz4='Tree LZ4',aes='LZ4 + AES')
phases=dict(before='Baseline',after='Codec + cursor',reads='Page reads',window='Batch reads')
data={}
for phase in phases:
    with (out/(phase+'.csv')).open() as f: data[phase]=list(csv.DictReader(f))
    assert len(data[phase])==490
def val(phase,engine,key,op='messages',den=1000,digits=2):
    g=[r for r in data[phase] if r['engine']==engine and r['operation']==op]
    assert len(g)==7 and len({r['order'] for r in g})==7
    return f'{statistics.median(int(r[key]) for r in g)/den:.{digits}f}'
def table(name,header,rows):
    lines=['#table(columns:(1fr,'+'auto,'*(len(header)-1)+'),inset:4pt,']
    for r in [header]+rows:
        lines.append(','.join('['+str(x)+']' for x in r)+',')
    Path('docs/seven-'+name+'.typ').write_text('\n'.join(lines+[')','']))
ops=['messages','update','get','phone','latest20','peers20']
header=['Path','Insert 25','Update','Get','Phone','Latest 20','Peers 20']
def times(phase,engine,key='p50_ns'):
    return [val(phase,engine,key,op) for op in ops]
for phase in phases:
    table(phase,header,[[label,*times(phase,e)] for e,label in cases.items()])
table('tail',header,[[label,*times('window',e,'p95_ns')] for e,label in cases.items()])
table('stages',['Tree LZ4']+header[1:],[[label,*times(p,'lz4')] for p,label in phases.items()])
table('memory',['Path','RSS start','RSS final','Lua start','Lua final','SQL','Dirty','File'],
    [[label,*[val(p,e,k,den=1024,digits=1) for k in ('rss_bytes','lua_bytes') for p in ('before','window')],
      val('window',e,'sqlite_bytes',den=1024,digits=1),val('window',e,'tree_dirty_pages',den=1,digits=0),
      val('window',e,'file_bytes',den=1024,digits=1)] for e,label in cases.items()])
table('jobs',['Path','Contacts','Jobs','Enqueue','Dispatch'],[[label,*[val('window',e,'p50_ns',op) for op in ['contacts','jobs','enqueue','react']]] for e,label in cases.items()])
with (out/'traffic.csv').open() as f:
    table('writes',['Mode','Page type','Frames','Used KiB','Encoded KiB','Issued KiB'],
        [[r['engine'],r['category'],r['frames'],*[f'{int(r[k])/1024:.1f}' for k in ('raw','compressed','issued')]] for r in csv.DictReader(f)])
table('heap',['Phase','RSS KiB','Lua KiB','Workspace B','Dirty pages','File KiB'],
    [[label,*[val(p,'lz4',k,den=d,digits=digits) for k,d,digits in
      [('rss_bytes',1024,1),('lua_bytes',1024,1),('workspace',1,0),('tree_dirty_pages',1,0),('file_bytes',1024,1)]]]
     for p,label in phases.items()])
