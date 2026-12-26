"""Million-row encrypted owner. This is not a seven-backend comparison."""
import csv, os, random, subprocess as sp, tempfile
from pathlib import Path
from run import counts,check
out=Path('build/benchmarks/scale')
out.mkdir(exist_ok=True,parents=True)
with tempfile.TemporaryDirectory(dir=out) as folder:
    d=Path(folder)
    key=d/'key'
    key.touch(mode=0o600)
    key.write_bytes(os.urandom(32))
    rng=random.Random(732)
    fixture=d/'bodies'
    fixture.write_bytes(b''.join((rng.randbytes(96).hex()[:96] if i%4==0 else
        ('Meet at station %d, bring the keys. '%i).ljust(96,' ')).encode() for i in range(64)))
    db=d/'store'
    cmd=['build/host/runner','benchmarks/workloads/bulk.lua','aes',db,'million',key,fixture]
    log=sp.check_output(cmd,text=True,timeout=1800).splitlines()
    check(log[-1]=='PASS' and log[-2].startswith('MEM,') and log[-3].startswith('TREE'),log[-3:])
    ops=counts('million')
    check(len(log)==len(ops)+3,'missing phase')
    for line,(op,n) in zip(log,ops.items()):
        check(line.split(',')[:3]==['TIME',op,str(n)],line)
    log.append('FILE,'+str(db.stat().st_size))
    (out/'million.log').write_text('\n'.join(log)+'\n')
    print(*log,sep='\n')
