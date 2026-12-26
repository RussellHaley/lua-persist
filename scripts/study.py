from pathlib import Path
import tempfile, subprocess, csv, sys, os
root=Path(__file__).resolve().parents[1]
study=sys.argv[1]
if study=='a':
    cases=[(p,k,'plain') for p in ['tree','sqlite'] for k in ['classic','legacy','msgpack','cbor','compact']]
elif study=='binary':
    cases=[('tree','compact',k) for k in ['plain','pack','lz4','aes','lz4+aes']]
elif study=='b':
    cases=[('tree','compact',k) for k in ['plain','pack','prefix','lz4','zstd','aes','lz4+aes','zstd+aes']]
else:
    raise ValueError(study)
dest=root/f'build/study/{study}.csv'
with dest.with_suffix('.partial').open('w') as f:
    writer=csv.writer(f,lineterminator='\n')
    writer.writerow('trial provider codec mode op samples total_ns p50_ns p95_ns max_ns bytes syncs peak_pages workspace rss lua sql file_bytes allocated'.split())
    for trial in range(3):
        for provider,codec,mode in cases[trial:]+cases[:trial]:
            print(trial+1,provider,codec,mode,flush=True)
            with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
                path=Path(tmp)/'db'
                key=Path(tmp)/'key'
                key.write_bytes(os.urandom(32))
                key.chmod(0o600)
                out=subprocess.check_output(['build/five/runner','spec/study/bench.lua',provider,codec,str(path),mode,str(key),study],text=True,cwd=root,timeout=90).splitlines()
                assert out[-1]=='PASS'
                mem=next(x.split(',')[1:4] for x in out if x.startswith('MEM,'))
                stats=next(x.split()[1:] for x in out if x.startswith('STATS'))
                times=[x.split(',')[1:] for x in out if x.startswith('TIME,')]
                assert len(times)==7 and len(stats)==4
                for t in times:
                    writer.writerow([trial+1,provider,codec,mode,*t,*stats,*mem,path.stat().st_size,path.stat().st_blocks*512])
                f.flush()
dest.with_suffix('.partial').replace(dest)
