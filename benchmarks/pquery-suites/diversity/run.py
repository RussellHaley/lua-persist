"""Run Suite 4 on disposable copies. Call from the SDK root with -B."""
import csv, math, platform, shlex, shutil, statistics, sys, time
from fixture import (argparse,hashlib,json,os,subprocess,tempfile,Path,HERE,SDK,HOST,
                     PROFILES,SIZES,NATIVE,env,sha,save,verify)
ARMS=['mbedtls','openssl','sqlite']
WORK='base_B peak_B retained_B native_B reads hits evictions written_B syncs peak_pages startup_B'.split()
def compile_tools(tmp):
    for name,src,lib in [('meter',HERE.parent/'meter.c','lua'),('sql',HERE/'prepared.c','sqlite3')]:
        opts=shlex.split(subprocess.check_output(['pkg-config','--cflags','--libs',lib],text=True))
        subprocess.run([os.environ.get('CC','cc'),'-O2','-Wall','-Wextra','-Werror','-Wno-unused-function',
            '-I',SDK/'benchmarks/workloads',src,*opts,'-o',tmp/name],check=True)
def provenance():
    sources=list((SDK/'persist').rglob('*.lua'))+list(HERE.glob('*.lua'))+[HERE/(v+'.py') for v in PROFILES+['fixture','run']]+[
        HERE/'prepared.c',HERE.parent/'meter.c',SDK/'benchmarks/workloads/meter.h']
    return dict(sources={str(p.relative_to(SDK)):sha(p) for p in sorted(sources)},
        modules={k:sha(p/'lp_native.so') for k,p in NATIVE.items()},
        platform=platform.platform(),python=sys.version,
        libraries={lib:subprocess.check_output(['pkg-config','--modversion',lib],text=True).strip() for lib in ['lua','sqlite3','openssl']},
        compiler=subprocess.check_output([os.environ.get('CC','cc'),'--version'],text=True).splitlines()[0])
def check_output(out,expected,phases,sql=False,sim=False):
    oracle=','.join(map(str,expected))
    results=[];work=[];counter={};rss=None;heap=[]
    for line in out.splitlines():
        tag,*v=line.split('\t')
        if tag=='result':
            if len(v)!=3 or v[2]!=oracle:raise ValueError((v,oracle))
            results.append((v[0],int(v[1])))
        elif tag=='work':
            assert len(v)==len(WORK)+1
            work.append((v[0],dict(zip(WORK,map(int,v[1:])))))
        elif tag=='counter':counter[v[0]]=v[1]
        elif tag=='sqlheap':heap.append(int(v[0]))
        elif tag=='plan':counter.setdefault('plan',[]).append(v[0])
        elif line.startswith('MEM,'):rss=int(line.split(',')[1])
    assert [v[0] for v in results]==phases,(results,out[-300:])
    assert sim or rss
    if sql:assert len(heap)==len(phases) and min(heap)>0
    else:assert [v[0] for v in work]==phases
    data=[]
    for i,(phase,ns) in enumerate(results):
        assert sim or ns>0,(phase,ns)
        row=dict(phase=phase,ns=ns,rss_B=rss,sqlite_B=heap[i] if sql else None)
        if not sql:row.update(work[i][1])
        data.append(row)
    return data,counter
def clone(folder,tmp,sql):
    path=tmp/'store'
    shutil.copyfile(folder/('snapshot.sqlite' if sql else 'snapshot.db'),path)
    if not sql:
        shutil.copyfile(folder/'synthetic.key',tmp/'test.key')
        (tmp/'test.key').chmod(0o600)
    return path
def invoke(folder,m,op,case,arm,trials,tools,cap=0,root=SDK):
    sql,expect,*statements=case
    mode='write' if statements else 'cap' if cap else 'read'
    phases=['write'] if statements else ['first']+['warm']*trials
    with tempfile.TemporaryDirectory(dir=tools) as td:
        tmp=Path(td)
        path=clone(folder,tmp,arm=='sqlite')
        if arm=='sqlite':
            cmd=[tools/'sql',path,str(trials),op,sql,*(statements[0] if statements else [])]
            e=None
        else:
            source=root if cap else HERE
            e=env(arm,root)
            if cap:e['PQ_LUA_LIMIT']=str(cap)
            cmd=[tools/'meter',source/'run.lua',path,tmp/'test.key',source/(m['profile']+'.lua'),
                 op,str(m['n']),str(trials),mode,','.join(m['rows'])]
            if mode=='read':phases.append('stats')
        p=subprocess.run(cmd,cwd=SDK,text=True,capture_output=True,timeout=900,env=e)
        if p.returncode:raise RuntimeError((arm,m['profile'],op,p.returncode,p.stderr[-700:],p.stdout[-350:]))
        data,counters=check_output(p.stdout,expect,phases,arm=='sqlite')
        return data,counters,path.stat().st_size
def execute(a,tools):
    manifest=provenance()
    manifest.update(trials=a.trials,started=time.time(),datasets=a.datasets,sizes=a.sizes,fixtures={},
        binaries={name:sha(tools/name) for name in ['meter','sql']})
    cols=['dataset','size','case','arm','trial','phase','ns','rss_B','sqlite_B',*WORK,'file_B','result_sha256']
    with (a.out/'samples.csv').open('w') as raw,(a.out/'counters.jsonl').open('w') as details:
        writer=csv.DictWriter(raw,fieldnames=cols)
        writer.writeheader()
        serial=0
        for size in a.sizes:
            for dataset in a.datasets:
                folder=a.fixtures/dataset/str(size)
                m=verify(folder)
                assert m['profile']==dataset and m['n']==size
                manifest['fixtures'][dataset+'/'+str(size)]=sha(folder/'manifest.json')
                cases=json.loads((folder/'cases.json').read_text())
                for op,case in cases.items():
                    if a.only and op not in a.only:continue
                    serial+=1
                    digest=hashlib.sha256(','.join(map(str,case[1])).encode()).hexdigest()
                    write=len(case)==3
                    for j in range(a.trials if write else 1):
                        rotation=(serial+j)%3
                        for arm in ARMS[rotation:]+ARMS[:rotation]:
                            key=dict(dataset=dataset,size=size,case=op,arm=arm)
                            data,counters,length=invoke(folder,m,op,case,arm,a.trials,tools)
                            print(json.dumps(dict(**key,process=j+1,counters=counters)),file=details)
                            for i,row in enumerate(data):
                                writer.writerow(dict(**key,trial=j+1 if write else i,**row,file_B=length,result_sha256=digest))
                    raw.flush(); details.flush()
                    print(size,dataset,op,'verified',flush=True)
                assert m==verify(folder)
    assert serial>0
    for k,v in provenance().items():assert manifest[k]==v,k
    manifest.update(finished=time.time(),cases=serial,only=a.only)
    save(a.out/'environment.json',manifest)
def args():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--fixtures',required=True,type=Path)
    ap.add_argument('--out',required=True,type=Path)
    ap.add_argument('--datasets',choices=PROFILES,nargs='+',default=PROFILES)
    ap.add_argument('--sizes',choices=SIZES,type=int,nargs='+',default=SIZES)
    ap.add_argument('--only',nargs='+')
    ap.add_argument('--trials',type=int,default=21)
    a=ap.parse_args()
    a.fixtures=a.fixtures.resolve()
    a.out=a.out.resolve()
    assert a.trials>=1
    a.out.mkdir(parents=True,exist_ok=False)
    return a
if __name__=='__main__':
    a=args()
    with tempfile.TemporaryDirectory() as td:
        tools=Path(td)
        compile_tools(tools)
        execute(a,tools)
