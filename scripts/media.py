from pathlib import Path
import csv,os,tempfile,subprocess
out=Path('build/media')
cases=[('final',mode) for mode in ('c','sqlite','lmdb','plain','lz4','aes')]+[(v,'lz4') for v in ('baseline','storage','portable')]
with (out/'read.partial').open('w') as f:
    w=csv.writer(f,lineterminator='\n')
    w.writerow('trial stage engine op samples total_ns p50_ns p95_ns max_ns lua_peak lua_growth rss file'.split())
    for i in range(len(cases)):
        for stage,mode in cases[i:]+cases[:i]:
            root=out/('read-'+stage)
            with tempfile.TemporaryDirectory(dir=out) as td:
                path=Path(td)/'db'
                key=Path(td)/'key'
                key.write_bytes(os.urandom(32))
                key.chmod(0o600)
                fixture='build/seven/bodies'
                args=[out/'raw',path,fixture] if mode=='c' else [root/'runner','spec/media/read.lua',root,mode,path,fixture,key]
                lines=subprocess.check_output(args,text=True,timeout=80).splitlines()
                assert lines[-1]=='PASS'
                timings=[r[1:] for r in csv.reader(lines) if r[0]=='TIME']
                memory={r[1]:(r[9],r[2]) for r in csv.reader(lines) if r[0]=='ALLOC'}
                rss=next(l.split(',')[1] for l in lines if l.startswith('MEM,'))
                assert len(timings)==34 and (mode=='c' or len(memory)==35)
                for row in timings:w.writerow([i+1,stage,mode,*row,*memory.get(row[0],('','')),rss,path.stat().st_size])
                print('PASS',i+1,stage,mode,flush=True)
                f.flush()
(out/'read.partial').replace(out/'read.csv')
