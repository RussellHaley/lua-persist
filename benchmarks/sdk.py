"""SDK lifecycle evidence. Self-contained, fresh encrypted databases, no handset."""
import csv,os,subprocess,tempfile,statistics
from pathlib import Path
from run import check
out=Path('build/benchmarks/sdk')
out.mkdir(exist_ok=True,parents=True)
ops=dict(growth25=40,reopen=20,cold=100,warm=100,count=30,filtered=30,range=30,
         rollback=100,autocommit=50,draft=50,observe=50,delete10=90,compact=1,authorized=100,denied=100)
rows=[]
for trial in range(1,8):
    providers=("mbedtls","openssl") if trial % 2 else ("openssl","mbedtls")
    for provider in providers:
        with tempfile.TemporaryDirectory(dir=out) as work:
            key=Path(work)/'key'
            key.touch(mode=0o600)
            key.write_bytes(os.urandom(32))
            cmd=['build/host/runner','benchmarks/sdk.lua',Path(work)/'db',key]
            lines=subprocess.check_output(cmd,text=True,timeout=180,
                env=dict(os.environ,LP_BENCH_CRYPTO=provider)).splitlines()
            check(len(lines)==len(ops)*2+2 and lines[-1]=='PASS' and lines[-2].startswith('MEM,'),lines[-3:])
            for i,(op,n) in enumerate(ops.items()):
                a=lines[2*i].split(',')
                b=lines[2*i+1].split(',')
                check(a[:3]==['TIME',op,str(n)] and b[:2]==['STATE',op],op)
                rows.append([trial,op,*map(int,a[2:]+b[2:]+lines[-2].split(',')[1:3]),provider])
with (out/'lifecycle.csv').open('w') as stream:
    w=csv.writer(stream,lineterminator='\n')
    w.writerow('trial operation n total_ns p50_ns p95_ns p99_ns max_ns heap_before heap_after heap_collected forced_gc_ns native_peak owner_written file_bytes rss lua_peak provider'.split())
    w.writerows(rows)
for provider in ("mbedtls","openssl"):
  for op in ops:
    values=[r for r in rows if r[1]==op and r[-1]==provider]
    print(provider,op,'p50 us',statistics.median(r[4] for r in values)/1000,'file bytes',statistics.median(r[14] for r in values))
print('PASS',len(rows),'SDK lifecycle phases')
