"""Sequential fresh processes. Rotate every group across the eight trials."""
from pathlib import Path
import os,csv,tempfile,subprocess,random
out=Path('build/compare')
dest=out/'trials.csv'
cases=[]
for backend in ['c','lua','sqlite']:
    for policy in ['base','vacuum']:cases.append((backend,'compact','plain',policy))
cases.append(('lmdb','compact','plain','copy'))
for mode in ['plain','mapped','pack','prefix','lz4','zstd','aes','lz4+aes','zstd+aes']:
    for policy in ['base','merge','idle','both']:
        cases.append(('mapped' if mode=='mapped' else 'tree','compact','plain' if mode=='mapped' else mode,policy))
for codec in ['classic','legacy','msgpack','cbor']:
    for backend,policy in [('tree','both'),('sqlite','vacuum'),('lmdb','copy')]:
        cases.append((backend,codec,'plain',policy))
assert len(set(cases))==55
with dest.with_suffix('.partial').open('w') as f:
    w=csv.writer(f,lineterminator='\n')
    w.writerow(('trial order pattern backend codec mode policy phase count total_ns p50_ns p95_ns max_ns initial file written syncs sql_peak tree_peak lua_peak rss').split())
    for trial in range(8):
        for pattern in ('purge','scattered'):
            order=cases.copy()
            random.Random(170+trial).shuffle(order)
            for num,(backend,codec,mode,policy) in enumerate(order):
                with tempfile.TemporaryDirectory(dir=out) as tmp:
                    path=Path(tmp)/'db'
                    key=Path(tmp)/'key'
                    key.write_bytes(os.urandom(32))
                    key.chmod(0o600)
                    cmd=[out/'raw',path,pattern,out/'bodies',policy] if backend=='c' else [
                         out/'runner','spec/compare/bench.lua',path,pattern,out/'bodies',backend,codec,mode,policy,key]
                    lines=subprocess.check_output(cmd,text=True,timeout=40).splitlines()
                    assert lines[-1]=='PASS'
                    timings={r[1]:r[2:] for r in csv.reader(lines) if r[0]=='TIME'}
                    alloc={r[1]:r[9] for r in csv.reader(lines) if r[0]=='ALLOC'}
                    rss=next(x.split(',')[1] for x in lines if x.startswith('MEM,'))
                    samples=[line.split() for line in lines if line.startswith('PHASE')]
                    assert len(samples)==(1 if policy in ['base','merge'] else 2)
                    for _,phase,*space in samples:
                        assert len(space)==6 and int(space[1])>0
                        if backend=='lmdb': space[2:4]=['','']
                        w.writerow([trial+1,num+1,pattern,backend,codec,mode,policy,phase,*timings[phase],*space,alloc.get(phase,0),rss])
            print('PASS',trial+1,pattern,flush=True)
            f.flush()
dest.with_suffix('.partial').replace(dest)
