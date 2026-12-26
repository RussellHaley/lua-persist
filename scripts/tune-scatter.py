"""Apply dispersed edits to clones of one baseline file. Cross-read every trial."""
import scale,tempfile,shutil,csv
from statistics import median
from pathlib import Path
out=Path('build/tune').resolve()
shutil.copy(scale.out/'runner',out/'runner')
scale.out=out
names=['base','write','map','final']
rows=[]
with tempfile.TemporaryDirectory(dir=out) as tmp:
    tmp=Path(tmp)
    seed=tmp/'seed.lua'
    seed.write_text(Path('spec/cache-study.lua').read_text().replace('encryption={keyFile=key}','encryption={keyRef=require("lab").issue(1)}'))
    scale.run('base',seed,tmp/'base','plain','seed','256')
    for trial in range(8):
        i=trial%len(names)
        for stage in names[i:]+names[:i]:
            path=tmp/'work'
            shutil.copyfile(tmp/'base',path)
            lines=scale.run(stage,'spec/tune/scatter.lua',path,'measure').splitlines()
            assert lines.pop()=='PASS' and len(lines)==6
            for k in (0,3):
                rows.append([trial,stage]+sum([x.split(',')[1:] for x in lines[k:k+3]],[]))
            reader='final' if stage=='base' else 'base'
            assert scale.run(reader,'spec/tune/scatter.lua',path,'verify')=='PASS'
        print('PASS',trial+1,flush=True)
with (out/'scatter.csv').open('w') as f:
    w=csv.writer(f)
    w.writerow('trial stage field n ns p50_ns p95_ns max_ns bytes syncs file native rss lua sqlite dirty'.split())
    w.writerows(rows)
for name in names:
    for op in ('body','stamp'):
        a=[r for r in rows if r[1]==name and r[2]==op]
        assert all(int(r[9])==800 for r in a)
        print(name,op,*[round(median(int(r[k]) for r in a)/scaleBy,3) for k,scaleBy in
            [(5,1000),(8,409600),(10,1024),(11,1024),(12,2**20),(13,1024)]])
