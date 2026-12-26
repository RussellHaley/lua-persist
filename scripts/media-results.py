from pathlib import Path
from statistics import median
import csv
def table(name,header,rows):
    lines=['#table(columns:(1fr,'+'auto,'*(len(header)-1)+'),inset:3pt,']
    for r in [header]+rows:lines.append(','.join('['+str(x)+']' for x in r)+',')
    Path('docs/media-'+name+'.typ').write_text('\n'.join(lines+[')','']))
with open('build/media/read.csv') as f: data=list(csv.DictReader(f))
assert len(data)==9*9*34
def m(op,mode='lz4',stage='final',field='p50_ns',scale=1000,d=2):
    group=[int(x[field]) for x in data if x['op']==op and x['engine']==mode and x['stage']==stage]
    assert len(group)==9
    return f'{median(group)/scale:.{d}f}'
sizes=['20','100','128','129','500','1000','5000','10000']
table('stages',['LZ4','Get','Phone','20','128','129','1,000','10,000'],[
    [title,*[m(op,stage=stage) for op in ('get1','phone1','rows20','rows128','rows129','rows1000','rows10000')]]
    for title,stage in [('Before','baseline'),('Storage','storage'),('Portable','portable'),('ARM CRC','final')]])
table('sizes',['Rows','Gets µs','Bulk µs','Peer µs','Each µs','Bulk KiB','Peer KiB','Each KiB'],[
    [n,*[m(k+n) for k in ('gets','rows','peers','each')],*[m(k+n,field='lua_peak',scale=1024,d=0) for k in ('rows','peers','each')]] for n in sizes])
table('paths',['Full rows','C SQL','LP SQL','LP LMDB','Tree','LZ4','LZ4 + AES'],[
    [n,*[m('rows'+n,mode) for mode in ['c','sqlite','lmdb','plain','lz4','aes']]] for n in sizes])
with open('build/seven/media.csv') as f: seven=list(csv.DictReader(f))
assert len(seven)==490
def timing(e,key,op='messages',scale=1000):
    group=[int(x[key]) for x in seven if x['operation']==op and x['engine']==e]
    assert len(group)==7
    return f'{median(group)/scale:.2f}'
labels=['C SQL','Lua SQL','LP SQLite','LP LMDB','Tree','LZ4','LZ4 + AES']
table('matched',['Path','Get','Phone','Phone p95','Last 20','Peers','Lua KiB','RSS MiB'],[
    [name,timing(e,'p50_ns','get'),timing(e,'p50_ns','phone'),timing(e,'p95_ns','phone'),
    timing(e,'p50_ns','latest20'),timing(e,'p50_ns','peers20'),timing(e,'lua_bytes',scale=1024),timing(e,'rss_bytes',scale=1048576)]
    for name,e in zip(labels,['c','lua','sqlite','lmdb','compact','lz4','aes'])])
