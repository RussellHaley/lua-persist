from pathlib import Path
import subprocess,csv,tempfile,sys
out=Path("build/cost")
for v in sys.argv[1:] or ['rc1','dense','badge','both']:
    root=str(out/'rc1') if v=='rc1' else ('build/cost/write' if v=='dense' else '.')
    with (out/(v+'.csv')).open('w') as f:
        w=csv.writer(f)
        w.writerow('variant mode rows trial load_ns bytes syncs file load_lua dirty_pages workspace toggle_bytes first_id rss op samples total_ns median_ns p95_ns worst_ns phase_lua reads'.split())
        for trial in range(1,4):
            for mode,n in [('plain',1000),('plain',100000),('lz4',100000)]:
                with tempfile.TemporaryDirectory(dir=out) as td:
                    lines=subprocess.check_output(['build/cost/runner','spec/cost/trial.lua',root,v,td+'/data',mode,str(n)],text=True,timeout=120)
                    phases={}; times=[]
                    for line in lines.splitlines():
                        k,*x=line.split(',')
                        if k=='PHASE': phases[x[0]]=x[1:]
                        if k=='TIME': times.append(x)
                        if k=='MEM': rss=x[0]
                        if k=='DATA': data=x
                    assert len(times)==4
                    for row in times:
                        w.writerow([v,mode,n,trial,*data,rss,*row,*phases.get(row[0],[-1,-1])])
                    f.flush()
                    print(v,mode,n,trial,data,flush=True)
