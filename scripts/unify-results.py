import csv
from pathlib import Path
from statistics import median
out=Path('build/unify')
rows=list(csv.DictReader((out/'mixed.csv').open()))
summary=[]
for name in ['base','wide','delta','metadata','idle','final']:
    group=[r for r in rows if r['format']==name]
    def med(k,op='update',unit=1):
        return median(int(r[k]) for r in group if r['phase']==op)/unit
    times=[]
    for trial in range(1,13):
        t=[r for r in group if int(r['trial'])==trial]
        assert len(t)==5 and sorted(r['phase'] for r in t)==['first','repeat','return','uniform','update']
        times.append(sum(int(r['total_ns']) for r in t)/1e6)
    summary.append([name,median(times),*[med('p50_ns',op,1000) for op in ('repeat','uniform','update')],med('p95_ns',unit=1000),
        med('written',unit=102400),med('disk',unit=1024),med('native_peak',unit=1024),med('lua_peak',unit=1024),med('rss',unit=2**20)])
def table(labels,rows):
    data=[labels]+[[r[0]]+[f'{v:.2f}' for v in r[1:]] for r in rows]
    return '#table(columns:'+str(len(labels))+',inset:3pt,\n'+''.join(''.join('['+v+'],' for v in r)+'\n' for r in data)+')\n'
def emit(name,labels,rows):
    with (out/(name+'.csv')).open('w') as f:
        w=csv.writer(f)
        w.writerow(labels)
        for r in rows:
            print(r[0],*[round(x,2) for x in r[1:]])
            w.writerow(r)
emit('summary','stage ms hot_us wide_us edit_us edit95_us write_KiB disk_KiB native_KiB lua_KiB rss_MiB'.split(),summary)
text=table(['Build','ms','Hot µs','Wide µs','Edit µs','Edit p95 µs'],[r[:6] for r in summary])
text+=table(['Build','Write KiB','File KiB','Native KiB','Lua KiB','RSS MiB'],[[r[0]]+r[6:] for r in summary])
lines=(out/'verify.log').read_text().splitlines()
data=[]
for key in ['base compact IDLE','final compact IDLE','final migrate COPY']:
    samples=[]
    for i,line in enumerate(lines):
        if line.startswith(key):
            v=list(map(int,line.split()[3:7]))
            rss,lua=map(int,lines[i+1].split(',')[1:3])
            samples.append([v[0]/1e6,v[1]/1024,v[2]/1024,v[3]/1024,lua/1024,rss/2**20])
    assert len(samples)==6
    data.append([key.split()[0]+' '+key.split()[1]]+list(map(median,zip(*samples))))
emit('maintenance','mode ms source_KiB result_KiB native_KiB lua_KiB rss_MiB'.split(),data)
text+='== Idle and offline work\n'+table(['Operation','ms','In KiB','Out KiB','Native KiB','Lua KiB','RSS MiB'],data)
Path('docs/unify-tables.typ').write_text(text)
