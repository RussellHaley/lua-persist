from pathlib import Path
import csv,statistics,sys
d=Path(__file__).parent
for path in d.glob('bulk-*e.csv'):
    print(path.name)
    data=list(csv.DictReader(path.open()))
    with path.with_suffix('.summary.csv').open('w') as f:
        w=csv.writer(f)
        w.writerow('engine total_ms contacts_us messages_us jobs_us get_us phone_us latest20_us peers20_us update_us enqueue_us react_us rss_MiB lua_KiB sqlite_KiB tree_KiB file_KiB'.split())
        for engine in ['aes','c','lua','sqlite','lmdb','compact','lz4']:
            rows=[r for r in data if r['engine']==engine]
            if not rows:continue
            assert len(rows)==70
            vals=[]
            for i in range(0,len(rows),10):
                trial=rows[i:i+10]
                vals.append([sum(int(r['total_ns']) for r in trial)/1e6,*[int(r['p50_ns'])/1e3 for r in trial],int(trial[0]['rss_bytes'])/2**20,*[int(trial[0][k])/1024 for k in ['lua_bytes','sqlite_bytes','native_peak','file_bytes']]])
            line=[engine,*[round(statistics.median(v),2) for v in zip(*vals)]]
            print(*line)
            w.writerow(line)
