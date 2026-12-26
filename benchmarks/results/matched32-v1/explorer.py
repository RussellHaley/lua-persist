import csv,json,statistics as st
from pathlib import Path
names={'aes':'Encrypted LP','c':'C SQLite','lua':'Lua SQLite','sqlite':'LP on SQLite','lmdb':'LP on LMDB','compact':'Native plain','lz4':'Native LZ4'}
data={}
for scale in ['base','large']:
    data[scale]={}
    rows=list(csv.DictReader(open('bulk-'+scale+'.csv')))
    assert len(rows)==539
    for engine,label in names.items():
        trials=[]
        for i in range(1,8):
            group=[v for v in rows if int(v['trial'])==i and v['engine']==engine]
            assert len(group)==11
            trial={'total':sum(int(v['total_ns']) for v in group)/1e6,'rss':int(group[0]['rss_bytes'])/2**20,'disk':int(group[0]['file_bytes'])/2**20}
            for r in group:
                for field,div in [('p50_ns',1000),('p95_ns',1000),('total_ns',1e6)]:trial[r['operation']+field]=int(r[field])/div
            trials.append(trial)
        data[scale][label]=trials
Path('explorer.html').write_text(Path('template.html').read_text().replace('__DATA__',json.dumps(data,separators=(',',':'))))
