"""Sequential matched comparison of indexed lookups and historical write cohorts.

Set LP_LOOKUP_BUNDLE to a working copy of the frozen study. Only generated
drivers run in temporary directories. Baseline snapshots remain read-only.
"""
import argparse,csv,os,json,tempfile,subprocess,shutil,random,datetime,platform
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[2]))
from run import counts,digest
HERE=Path(__file__).resolve().parent
ROOT=Path(os.environ.get('LP_LOOKUP_BUNDLE','.')).resolve()
BENCH=HERE.parents[1]
LIBS={'mbedtls':'pool-mbedtls','aes':'pool'}
def check(b,m):
    if not b: raise ValueError(m)
def driver(test):
    bulk=(BENCH/'workloads/bulk.lua').read_text()
    if test=='historical':return bulk
    if test=='phone':return bulk[:bulk.index('timed("phone"')]+(HERE/'driver/phone.lua').read_text()
    if test=='insert':return bulk[:bulk.index('crud(100,25,3,"100")')]+(HERE/'driver/insert.lua').read_text()
    if test=='seed':return bulk[:bulk.index('open(0)\ntimed("get"')]+'print("PASS")\n'
def stamp():return datetime.datetime.now(datetime.timezone.utc).isoformat()
def run(a):
    h=a.host.resolve()
    check('LP_LOOKUP_BUNDLE' in os.environ,'Set LP_LOOKUP_BUNDLE to the extracted study')
    arms=a.versions
    check(len(set(arms))==len(arms) and a.rounds>0 and a.rounds%len(arms)==0,'use complete rotations')
    for v in set(arms)|{'release'}:
        check(Path(v).name==v and v not in ('','..','.') and (ROOT/'sdk'/v/'persist/init.lua').is_file(),v)
    ref=json.loads((ROOT/'reference.json').read_text())
    def hashes():
        files=[ROOT/'bodies']
        for ver in sorted(set(arms)|{'release'}):files+=sorted((ROOT/'sdk'/ver/'persist').rglob('*.lua'))
        return {'driver/bulk.lua':digest(BENCH/'workloads/bulk.lua'),'driver/run.py':digest(BENCH/'run.py'),**{str(f.relative_to(HERE)):digest(f) for f in HERE.rglob('*') if f.suffix in ('.py','.lua')}}|{str(f.relative_to(ROOT)):digest(f) for f in files}|{'build/host/'+str(f.relative_to(h)):digest(f) for f in [h/'runner',*[h/v/'lp_native.so' for v in LIBS.values()]]}
    inputs=hashes()
    check(inputs['bodies']==ref['fixture'] and inputs['driver/bulk.lua']==ref['sources']['benchmarks/workloads/bulk.lua'],'inputs')
    if a.match:check(all(v==ref['modules'][k] for k,v in inputs.items() if k.startswith('build/')),'host')
    out=a.out.resolve()
    out.mkdir(parents=True,exist_ok=False)
    env=dict(versions=arms,sizes=a.sizes,rounds=a.rounds,tests=a.tests,inputs=inputs,started=stamp(),system=platform.platform())
    # None runs the unchanged historical driver. False creates the round's
    # closed seed. True replays a private copy for one isolated comparison.
    def single(ver,lib,size,script,where,seed=None):
        with tempfile.TemporaryDirectory(dir=where) as td:
            t=Path(td)
            shutil.copytree(ROOT/'sdk'/ver/'persist',t/'persist')
            mod=Path(LIBS[lib])/'lp_native.so'
            dest=t/'build/host'/mod
            dest.parent.mkdir(parents=True)
            shutil.copyfile(h/mod,dest)
            if seed:
                shutil.copyfile(where/'seed',t/'db')
                shutil.copyfile(where/'secret',t/'key')
                (t/'key').chmod(0o600)
            else:
                with open(os.open(t/'key',os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600),'wb') as f:f.write(os.urandom(32))
            (t/'work.lua').write_text(script)
            r=subprocess.run([h/'runner','work.lua',lib,'db',size,'key',ROOT/'bodies'],cwd=t,text=True,capture_output=True,timeout=1200)
            check(not r.returncode and r.stdout.endswith('PASS\n'),r.stderr or r.stdout[-300:])
            if seed is False:
                shutil.copyfile(t/'db',where/'seed')
                shutil.copyfile(t/'key',where/'secret')
                (where/'secret').chmod(0o600)
            return r.stdout
    with (out/'raw.jsonl').open('w') as raw,(out/'trials.partial').open('w') as log:
        w=csv.writer(log)
        w.writerow('test engine size round position version operation n total_ns p50_ns p95_ns p99_ns max_ns heap_delta_kib'.split())
        rng=random.Random(a.seed)
        for size in a.sizes:
            for test in a.tests:
                script=driver(test)
                seed=test!='historical'
                if seed:
                    crop='open()\nfor _,case in ipairs'
                    script=script[:script.index(crop)]+script[script.index('open(0)\ntimed("get"'):]
                (out/(test+'.lua')).write_text(script)
                for i in range(a.rounds):
                    if i%len(arms)==0:
                        order=arms[:]
                        rng.shuffle(order)
                    j=i%len(arms)
                    rot=order[j:]+order[:j]
                    for lib in list(LIBS)[::1 if i%2==0 else -1]:
                        with tempfile.TemporaryDirectory(dir=out) as d:
                            t=Path(d)
                            if seed:single('release',lib,size,driver('seed'),t,False)
                            for pos,ver in enumerate(rot if lib=='mbedtls' else rot[::-1],1):
                                data=single(ver,lib,size,script,t,seed if seed else None)
                                hdr=[test,lib,size,i+1,pos,ver]
                                print(json.dumps([hdr,data]),file=raw,flush=True)
                                heap={l.split()[1]:l.split()[2] for l in data.splitlines() if l.startswith('heap')}
                                need=counts(size)
                                if test=='phone':
                                    need={'get':500,'entry':300}|{x+'_'+m:n for x in ['construct','execute','complete'] for m,n in [('auto',7200),('paused',1200)]}
                                elif test=='insert':
                                    need={k:v for k,v in need.items() if k not in ['contacts','jobs','messages'] and not k.endswith(('1000','100serial'))}
                                    for v in ['create','edit','delete']:need[v+'100']=32
                                    need['seq1000']=need['many1000']=10
                                for l in data.splitlines():
                                    if l.startswith('TIME,'):
                                        _,name,n,*vals=l.split(',')
                                        check(int(n)==need.pop(name) and len(vals)==5,l)
                                        w.writerow([*hdr,name,n,*vals,heap.get(name,'')])
                                check(not need,need)
                                log.flush()
                    print(size,test,i+1,a.rounds,flush=True)
    check(inputs==hashes(),'source changed')
    (out/'trials.partial').rename(out/'trials.csv')
    env.update(completed=stamp(),sha256=digest(out/'trials.csv'),raw=digest(out/'raw.jsonl'))
    (out/'environment.json').write_text(json.dumps(env,indent=2))
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--host',type=Path,required=True)
    p.add_argument('--out',type=Path,required=True)
    p.add_argument('--versions',nargs='+',default=['release','before','candidate'])
    p.add_argument('--sizes',nargs='+',default=['base'],choices=['small','base','large'])
    p.add_argument('--tests',nargs='+',default=['phone','insert'],choices=['phone','insert','historical'])
    p.add_argument('--rounds',type=int,default=6)
    p.add_argument('--seed',type=int,default=451)
    p.add_argument('--match',action='store_true')
    run(p.parse_args())
