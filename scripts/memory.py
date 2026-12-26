"""Run a frozen revision or the collector matrix sequentially."""
import csv,random,sys,subprocess,tempfile
from pathlib import Path
out=Path('build/memory')
stage=sys.argv[1]
assert stage in list('0123456')+['solo'+str(i) for i in range(2,7)]
source=out/('5' if stage=='6' else stage)
fixture=out/'bodies'
rand=random.Random(732)
fixture.write_bytes(b''.join((rand.randbytes(96).hex()[:96] if i%4==0 else
    ('Meet at station %d, bring the keys. '%i).ljust(96,' ')).encode() for i in range(64)))
code=Path('spec/seven/workload.lua').read_text().split('\n',1)[1]
marker='local function timed(name,n,fn)'
assert code.count(marker)==1
(out/'workload.lua').write_text(code.replace(marker,marker+'\n    begin_sample()'))
modes=['default','inc','gen','tight','smallgen','low','lean'] if stage=='6' else ['default']
if stage=='solo6': modes=['gen']
dest=out/(stage+'.csv')
with dest.with_suffix('.partial').open('w') as f:
    w=csv.writer(f,lineterminator='\n')
    w.writerow('trial mode workload op samples total_ns p50_ns p95_ns max_ns growth requests b32 b64 b128 b512 bigger peak live steps cpu_ns gc_ns pause95_ns pause_max_ns rss retained'.split())
    for trial in range(5):
        for mode in modes[trial:]+modes[:trial]:
            print(stage,mode,trial+1,flush=True)
            for work in ('lz4','0','1','4','8','8d'):
                with tempfile.TemporaryDirectory(dir=out) as td:
                    cmd=[out/'runner','spec/memory/run.lua',work,Path(td)/'db','base' if work=='lz4' else work,'-',fixture,source,mode]
                    lines=subprocess.check_output(cmd,text=True,timeout=30).splitlines()
                    assert lines[-1]=='PASS'
                    times={x[1]:x[2:] for x in csv.reader(lines) if x[0]=='TIME'}
                    alloc={x[1]:x[2:] for x in csv.reader(lines) if x[0]=='ALLOC'}
                    assert len(times)==(10 if work=='lz4' else 3) and len(alloc)==len(times)+1
                    rss=next(x.split(',')[1] for x in lines if x.startswith('MEM,'))
                    retained=next(x.split(',')[1] for x in lines if x.startswith('KEPT,'))
                    times['all']=[1,sum(int(t[1]) for t in times.values()),'','','']
                    for op,stats in times.items():
                        a=alloc[op]
                        assert sum(map(int,a[2:7]))==int(a[1])
                        w.writerow([trial+1,mode,work,op,*stats,*a,rss,retained])
                    f.flush()
dest.with_suffix('.partial').replace(dest)
