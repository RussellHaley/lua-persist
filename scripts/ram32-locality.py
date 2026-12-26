"""Extra locality checks. Run after python3 scripts/ram32.py."""
import csv,shutil,tempfile,statistics
from pathlib import Path
import scale
out=Path('build/ram32').resolve()
scale.out=out
source=Path('spec/cache-study.lua').read_text().split('local function hot(')[0]
source=source.replace('encryption={keyFile=key}','encryption={keyRef=require("lab").issue(1)},largeVolume=true')
spec=out/'locality.lua'
spec.write_text(source+Path('spec/ram32/locality.lua').read_text())
labels=['scrub','both','read']
with tempfile.TemporaryDirectory(dir=out) as tmp, (out/'locality.csv').open('w') as f:
    rows=csv.writer(f)
    rows.writerow('trial build phase count total_ns p50 p95 max reads hits pages cache native_peak rss lua_peak sqlite dirty'.split())
    seed=Path(tmp)/'seed'
    scale.run('scrub',spec,seed,'base','seed','256')
    for trial in range(18):
        j=trial%3
        for name in labels[j:]+labels[:j]:
            path=Path(tmp)/'run'
            shutil.copyfile(seed,path)
            lines=scale.run(name,spec,path,name,'test','256' if name=='scrub' else '32').splitlines()
            assert lines.pop()=='PASS' and len(lines)==15
            for i in range(0,len(lines),3):
                rows.writerow([trial+1,name]+sum([line.split(',')[1:] for line in lines[i:i+3]],[]))
        f.flush()
data=list(csv.DictReader((out/'locality.csv').open()))
for name in labels:
    for phase in ['warm','skew','spread','switch','steady']:
        subset=[r for r in data if r['build']==name and r['phase']==phase]
        assert len(subset)==18
        print(name,phase,*[statistics.median(int(r[k]) for r in subset) for k in ['total_ns','p50','p95','reads']])
