import csv,statistics
from pathlib import Path
root=Path('build/ram32')
rows=list(csv.DictReader((root/'mixed.csv').open()))
with (root/'summary.csv').open('w') as f:
    w=csv.writer(f)
    w.writerow('variant mixed_ms first_us repeat_us scattered_us p95_us index_us edit_us purge_us reads native_KiB lua_KiB RSS_MiB disk_KiB written_KiB random_us random_reads sequential_us random_phase_ms'.split())
    for variant in dict.fromkeys(r['variant'] for r in rows):
        allrows=[r for r in rows if r['variant']==variant]
        assert len(allrows)==24*8
        data=[]
        for i in range(0,len(allrows),8):
            trial=allrows[i:i+8]
            assert [r['phase'] for r in trial]==['first','repeat','uniform','return','random','sequential','index','update']
            end=trial[-1]
            phases=trial[:4]+trial[-1:]
            data.append([sum(int(r['total_ns'])+int(r['purge_ns']) for r in phases)/1e6,
                *[int(trial[k]['p50'])/1000 for k in [0,1,2]],int(trial[2]['p95'])/1000,
                *[int(trial[k]['p50'])/1000 for k in [6,7]],statistics.median(int(r['purge_ns']) for r in phases)/1000,
                int(trial[2]['reads']),int(end['native_peak'])/1024,int(end['lua_peak'])/1024,int(end['rss'])/2**20,
                int(end['logical'])/1024,int(end['written'])/1024,int(trial[4]['p50'])/1e3,int(trial[4]['reads']),int(trial[5]['p50'])/1e3,int(trial[4]['total_ns'])/1e6])
        result=[variant,*[round(statistics.median(c),3) for c in zip(*data)]]
        w.writerow(result)
        print(*result)
