"""Matched encrypted PTree time windows. Store preparation never overwrites fixtures."""
import argparse, csv, json, math, os, shutil, statistics, subprocess, tempfile
from pathlib import Path
from advanced import DATASETS, cases, digest, source_rows, verify_packed_fixtures
HERE=Path(__file__).resolve().parent
layouts=('plain','cover','compound')
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for k in ('bundle','stores','control','candidate','meter','native'):
        parser.add_argument('--'+k,type=Path,required=True)
    parser.add_argument('--prepare',action='store_true')
    parser.add_argument('--out',type=Path)
    parser.add_argument('--trials',type=int,default=21)
    parser.add_argument('--datasets',nargs='+',default=DATASETS,choices=DATASETS)
    parser.add_argument('--mode',choices=['reads','writes','both'],default='both')
    parser.add_argument('--pace',action='store_true')
    parser.add_argument('--matched',action='store_true',help='compare two SDKs with deferred previews across all three layouts')
    parser.add_argument('--subset',action='store_true',help='skip the old SDK for secondary runs')
    a=parser.parse_args()
    if a.matched and a.subset: parser.error("choose one comparison mode")
    if a.trials<1 or a.trials>150 or not (a.prepare or a.out): parser.error('check trial count and destination')
    for k,p in vars(a).items():
        if isinstance(p,Path):setattr(a,k,p.resolve())
    verify_packed_fixtures(a.bundle)
    stores=a.stores
    def run(sdk,script,*args):
        env={**os.environ,'LUA_PATH':f'{sdk}/?.lua;{sdk}/?/init.lua','LUA_CPATH':str(a.native/'?.so')}
        return subprocess.check_output([a.meter,HERE/('window-'+script+'.lua'),*map(str,args)],env=env,text=True).splitlines()
    def manifest():
        return {str(f.relative_to(stores)):digest(f) for f in [stores/'synthetic.key',*sorted(stores.glob('*/*.db'))]}
    if a.prepare:
        stores.mkdir(parents=True,exist_ok=False)
        key=stores/'synthetic.key'
        shutil.copyfile(a.bundle/'datasets/synthetic.key',key)
        key.chmod(0o600)
        for ds in DATASETS:
            folder=stores/ds
            folder.mkdir()
            for layout in layouts:
                db=folder/(layout+'.db')
                src=a.bundle/'datasets'/ds
                if layout=='plain':shutil.copyfile(src/'snapshot.db',db)
                else:run(a.control,'seed',src,db,key,layout)
                print(ds,layout,run(a.candidate,'verify',db,key,src),flush=True)
        (stores/'manifest.json').write_text(json.dumps(manifest(),indent=2)+'\n')
    if not a.out:return
    stored=json.loads((stores/'manifest.json').read_text())
    assert manifest()==stored
    assert all(stored[f'{ds}/plain.db']==digest(a.bundle/'datasets'/ds/'snapshot.db') for ds in DATASETS)
    def inputs():
        return {'stores':stored,'native':digest(a.native/'lp_native.so'),'meter':digest(a.meter),
            'trials':a.trials,'pace':a.pace,'cap':os.getenv('PQ_LUA_LIMIT'),
            'runner':{f.name:digest(f) for f in [Path(__file__),HERE/'advanced.py',*HERE.glob('window-*.lua')]},
            'sdk':{k:{str(f.relative_to(sdk)):digest(f) for f in sorted((sdk/'persist').rglob('*.lua'))}
                   for k,sdk in [('current',a.control),('tuned',a.candidate)]}}
    before=inputs()
    a.out.mkdir(parents=True,exist_ok=False)
    with (a.out/'reads.csv').open('w') as rf,(a.out/'writes.csv').open('w') as wf,(a.out/'samples.csv').open('w') as sf:
        reads,writes,samples=map(csv.writer,(rf,wf,sf))
        prefix='dataset case sdk layout'.split()
        reads.writerow(prefix+'median_ns p95_ns items pages visited primary probes membership decoded_bytes hits checks reads lua_growth lua_peak native_peak index covered deferred'.split())
        writes.writerow(prefix+'trial elapsed_ns bytes reads syncs spills lua_growth lua_peak native_peak'.split())
        samples.writerow(prefix+['trial','elapsed_ns'])
        for ds in a.datasets:
            src=a.bundle/'datasets'/ds
            bodies={int(r[0]):r[5] for r in source_rows(src,'messages')}
            jobs=[r for r in cases(src) if r[1] in ('screen','window')]
            jobs += [(label.replace('screen','preview'),'preview',city,lo,hi,access,ids)
                     for label,op,city,lo,hi,access,ids in jobs if op=='screen' and access=='warm']
            if a.mode!='reads':
                jobs += [(f'{op}_{width}','write',op,width,max(r[4] for r in jobs),'',[])
                         for op in ('insert','flag','account','body','move','delete') for width in (1,20)]
            for i,(label,op,city,lo,hi,access,ids) in enumerate(jobs):
                write=op=='write'
                if not write and a.mode=='writes':continue
                arms=[('tuned',v) for v in layouts]
                if a.matched and not write:arms.extend(('current',v) for v in layouts)
                elif not write and not a.subset:arms+=[('current','plain'),('current','cover')]
                shift=i%len(arms)
                for version,layout in arms[shift:]+arms[:shift]:
                    sdk=a.control if version=='current' else a.candidate
                    headers=[ds,label,version,layout]
                    with tempfile.TemporaryDirectory() as td:
                        db=Path(td)/'trial.db'
                        shutil.copyfile(stores/ds/(layout+'.db'),db)
                        key=Path(td)/'synthetic.key'
                        shutil.copyfile(stores/'synthetic.key',key)
                        key.chmod(0o600)
                        if write:
                            lines=run(sdk,'write',db,key,city,len(bodies),hi,lo,a.trials)
                            assert lines.pop()=='verified' and len(lines)==a.trials
                            for j,line in enumerate(lines,1):
                                tag,*fields=line.split('\t')
                                assert tag=='write' and int(fields[0])==j and len(fields)==9
                                writes.writerow(headers+fields)
                        else:
                            lines=run(sdk,'read',db,key,op,city,lo,hi,a.trials,access,'pace' if a.pace else 'auto')
                            work=lines.pop(-2).split('\t')
                            assert work[0]=='work' and len(work)==16
                            expected=','.join(f'{x}/{bodies[x]}' if op=='preview' else str(x) for x in ids)
                            times=[]
                            for line in lines:
                                tag,t,result=line.split('\t')
                                assert tag=='result' and result==expected,headers
                                times.append(int(t))
                            assert len(times)==a.trials+2 and times.pop()==-1 and times.pop(0)==0
                            if layout=='cover':
                                want=(len(ids) if version=='tuned' or a.matched else int(work[2])) if op=='preview' else 0
                                assert int(work[3])==want,(headers,work,want)
                            assert work[-3]==('unreadTime' if layout=='compound' else 'timestamp')
                            for j,t in enumerate(times,1):samples.writerow(headers+[j,t])
                            reads.writerow(headers+[statistics.median(times),sorted(times)[math.ceil(len(times)*.95)-1],len(ids),*work[1:]])
                for file in (rf,wf,sf):file.flush()
                print(ds,label,'verified',flush=True)
    assert manifest()==stored and before==inputs()
    if a.matched:before['matched']=True
    (a.out/'environment.json').write_text(json.dumps(before,indent=2)+'\n')
if __name__=='__main__': main()
