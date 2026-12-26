from pathlib import Path
import tempfile,subprocess,csv,os
out=Path('build/lookup')
with (out/'results.partial').open('w') as f:
    w=csv.writer(f,lineterminator='\n')
    w.writerow('trial mode aes op samples total_ns p50_ns p95_ns max_ns rss lua sql dirty file_bytes written reads'.split())
    cases=[(m,a) for a in [0,1] for m in ('baseline','fused','partial','full')]
    for i in range(8):
        for mode,aes in cases[i:]+cases[:i]:
            print(i+1,mode,aes,flush=True)
            with tempfile.TemporaryDirectory(dir=out) as td:
                path=Path(td)/'db'
                key=Path(td)/'key'
                key.write_bytes(os.urandom(32))
                key.chmod(0o600)
                args=['build/five/runner','spec/lookup/workload.lua',mode,str(path)]
                if aes: args.append(str(key))
                lines=subprocess.check_output(args,text=True,timeout=60).splitlines()
                assert lines[-1]=='PASS'
                mem=next(l.split(',')[1:] for l in lines if l.startswith('MEM,'))
                def counters(tag):
                    return {l.split()[1]:l.split()[2] for l in lines if l.startswith(tag)}
                writes,reads=counters('WRITE'),counters('READS')
                times=[l.split(',')[1:] for l in lines if l.startswith('TIME,')]
                assert len(times)==9 and len(writes)==4
                for row in times:
                    w.writerow([i+1,mode,aes,*row,*mem,path.stat().st_size,writes.get(row[0],''),reads.get(row[0],'')])
                f.flush()
(out/'results.partial').replace(out/'results.csv')
