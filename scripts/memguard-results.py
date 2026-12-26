from pathlib import Path
import csv,statistics,sys
sweep="sweep" in sys.argv
out=Path('build/memguard')
rows=list(csv.DictReader((out/('sweep.csv' if sweep else 'mixed.csv')).open()))
with (out/('sweep-summary.csv' if sweep else 'summary.csv')).open('w') as f:
    w=csv.writer(f)
    w.writerow('variant total_ms repeat_us scattered_us update_us native_KiB lua_KiB RSS_MiB file_KiB written_KiB slots'.split())
    for name in dict.fromkeys(r['variant'] for r in rows):
        data=[r for r in rows if r['variant']==name]
        assert len(data)==(28 if sweep else 27)*5
        values=[]
        for i in range(0,len(data),5):
            trial=data[i:i+5]
            assert [r['phase'] for r in trial]==['first','repeat','uniform','return','update']
            r=trial[-1]
            values.append([sum(int(t['ns']) for t in trial)/1e6,
                *[int(trial[j]['p50'])/1000 for j in (1,2,4)],
                int(r['native_peak'])/1024,int(r['lua_peak'])/1024,int(r['rss'])/2**20,
                int(r['logical'])/1024,int(r['written'])/1024,int(r['slots'] or 0)])
        result=[name,*[round(statistics.median(col),3) for col in zip(*values)]]
        print(*result)
        w.writerow(result)
