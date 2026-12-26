"""Samples use fresh stores. Allocation ownership runs in a separate process."""
from pathlib import Path
import random,csv,sys,subprocess,tempfile
out=Path('build/footprint')
fixture=out/'bodies'
rand=random.Random(732)
fixture.write_bytes(b''.join((rand.randbytes(96).hex()[:96] if i%4==0 else
    ('Meet at station %d, bring the keys. '%i).ljust(96,' ')).encode() for i in range(64)))
code=Path('spec/seven/workload.lua').read_text().split('\n',1)[1]
marker='local function timed(name,n,fn)'
assert code.count(marker)==1
code=code.replace(marker,marker+'\n    begin_sample()')
def collect(rev):
    root=out/rev
    workload=code
    if rev in ('current','release','trim','source','1','2','3','4','bulk'):
        a=code.index('        db:transaction(function()',code.index('    seed=function',code.index('local persist=')))
        b=code.index('        if kind=="jobs" then react()',a)
        workload=code[:a]+Path('spec/footprint/seed.lua').read_text()+code[b:]
    if rev in ('current','release','trim','source','3','4','journal'):
        workload=workload.replace('journal=true','journal=true,compactJournal=true')
    if rev=='trim':
        workload=workload.replace('journal=true','journal=true,trimBytes=16384,maxBytes=2097152')
    tagged=workload.replace('local bodies={}', 'phase("Fixture")\nlocal bodies={}').replace('fixture:close()', 'fixture:close()\nphase("Harness")').replace('open()\nfor _,case','phase("Open and workload")\nopen()\nfor _,case')
    assert 'phase("Open and workload")' in tagged
    for name,text in [('runner',workload),('tag',tagged)]:
        script=root/(name+'.lua')
        script.write_text(text)
        with (root/(name+'.partial')).open('w') as f:
            w=csv.writer(f,lineterminator='\n')
            if name=='runner':
                w.writerow('trial op samples total_ns p50_ns p95_ns max_ns growth requests b32 b64 b128 b512 bigger peak live steps cpu_ns gc_ns pause95_ns pause_max_ns rss retained issued workspace file'.split())
            else: w.writerow('trial origin bytes blocks'.split())
            for i in range(5):
                with tempfile.TemporaryDirectory(dir=out) as td:
                    db=Path(td)/'db'
                    lines=subprocess.check_output([root/name,'spec/footprint/run.lua','lz4',db,'base','-',fixture,root/'packed' if rev in ('4','modules','release','trim') else root,script],text=True,timeout=45).splitlines()
                    assert lines[-1]=='PASS'
                    retained=int(next(x.split(',')[1] for x in lines if x.startswith('KEPT,')))
                    if name=='tag':
                        owners=[x[1:] for x in csv.reader(lines) if x[0]=='OWNER']
                        assert sum(int(x[1]) for x in owners)==retained
                        for row in owners:w.writerow([i+1,*row])
                        continue
                    times={x[1]:x[2:] for x in csv.reader(lines) if x[0]=='TIME'}
                    alloc={x[1]:x[2:] for x in csv.reader(lines) if x[0]=='ALLOC'}
                    assert len(times)==10 and len(alloc)==11
                    rss=next(x.split(',')[1] for x in lines if x.startswith('MEM,'))
                    workspace,issued=next(x.split()[1:] for x in lines if x.startswith('TREE'))
                    times['all']=[1,sum(int(t[1]) for t in times.values()),'','','']
                    for op,stats in times.items():w.writerow([i+1,op,*stats,*alloc[op],rss,retained,issued,workspace,db.stat().st_size])
        (root/(name+'.partial')).replace(root/(name+'.csv'))
    print('PASS',rev,flush=True)
for revision in sys.argv[1:]:collect(revision)
