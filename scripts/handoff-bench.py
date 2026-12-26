"""Rotate cumulative encrypted builds against a single shared seed."""
import handoff as h
import sys,csv,os,tempfile,shutil
from pathlib import Path
names=['base','h09','h10','h11','h12'][:int(sys.argv[1]) if len(sys.argv)>1 else 5]
for name in names:h.build(name)
h.secrets=os.urandom(96)
with tempfile.TemporaryDirectory(dir=h.out) as tmp:
    tmp=Path(tmp)
    spec=tmp/'matched.lua'
    src=Path('spec/cache-study.lua').read_text()
    assert 'encryption={keyFile=key}' in src
    spec.write_text(src.replace('encryption={keyFile=key}','encryption=key=="opaque" and {keyRef=require("lab").issue(1)} or {keyFile=key}'))
    def call(name,path,phase):
        key=tmp/'test.key'
        if name=='base':
            key.touch(mode=0o600)
            key.write_bytes(h.secrets[:32])
        try:return h.run(name,spec,path,key if name=='base' else 'opaque',phase,'256')
        finally:key.unlink(missing_ok=True)
    call('h09',tmp/'seed','seed')
    print('seed bytes', (tmp/'seed').stat().st_size,flush=True)
    with (h.out/('bench.csv' if len(names)==5 else 'pilot.csv')).open('w') as f:
        w=csv.writer(f)
        w.writerow('trial stage phase n total_ns p50_ns p95_ns max_ns reads hits pages cache_bytes native_peak rss lua_peak sqlite dirty'.split())
        for i in range(2*len(names)):
            j=i%len(names)
            order=names[j:]+names[:j]
            for name in (order if i<len(names) else reversed(order)):
                shutil.copyfile(tmp/'seed',tmp/'run')
                lines=call(name,tmp/'run','measure').splitlines()
                assert lines.pop()=='PASS' and len(lines)==15
                for k in range(0,len(lines),3):
                    w.writerow([i+1,name]+sum([x.split(',')[1:] for x in lines[k:k+3]],[]))
                f.flush()
            print('PASS round',i+1,flush=True)
    if len(names)==5:
        jobs=[('base','open'),('h09','open'),('h09','failure'),('h10','failure'),
              ('h11','limits'),('h11','preflight'),('h11','ordinary'),('h12','writer')]
        with (h.out/'features.csv').open('w') as f:
            w=csv.writer(f)
            w.writerow('trial stage task n total_ns p50_ns p95_ns max_ns native_peak rss lua_peak sqlite dirty'.split())
            for i in range(len(jobs)):
                for stage,task in jobs[i:]+jobs[:i]:
                    key=tmp/'test.key'
                    if stage=='base':
                        key.touch(mode=0o600)
                        key.write_bytes(h.secrets[:32])
                    path=tmp/'one'
                    try:
                        lines=h.run(stage,'spec/handoff/cost.lua',path,key if stage=='base' else 'opaque',task).splitlines()
                    finally:
                        key.unlink(missing_ok=True)
                        path.unlink(missing_ok=True)
                    assert lines.pop()=='PASS' and len(lines)==3
                    w.writerow([i+1,stage]+sum([line.split(',')[1:] for line in lines],[]))
                f.flush()
                print('PASS feature round',i+1,flush=True)
