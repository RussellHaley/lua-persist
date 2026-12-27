"""Matched host contract v3. Run from SDK root. No reusable keys or databases."""
import csv, datetime, hashlib, json, os, platform, random, subprocess as sp, sys, tempfile
from pathlib import Path

ENGINES_V2 = ['c','lua','sqlite','lmdb','compact','lz4','aes']
ENGINES = ['c','lua','sqlite','lmdb','compact','lz4','mbedtls','aes']
SIZES = {'small':(100,1000,100),'base':(1000,10000,1000),
         'large':(10000,100000,100000),'million':(1000,1000000,1000)}
MODES = {'quick':(['small'],1),'full':(['base','large'],7),'scale':(['million'],1)}
def schedule(contract,mode):
    check(contract in (2,3),'unknown contract')
    engines=ENGINES_V2 if contract==2 else ENGINES
    sizes,reps=MODES[mode]
    if contract==3 and mode=='full': reps=len(engines)
    return engines,sizes,reps
FIELDS = 'size trial order engine operation n total_ns p50_ns p95_ns p99_ns max_ns rss_bytes lua_bytes sqlite_bytes dirty_pages file_bytes workspace native_written native_peak'.split()
DEPENDENCIES = {'lmdb':('build/lmdb','3a29a24777c82a0165de813ae696a5068b5add30'),
                'lz4':('build/study/deps/lz4','e77959bd33ba139156219bbe939206564062a5b3'),
                'mbedtls':('build/study/deps/mbedtls','82e69999f91126589a28b70dd75b69fbcabe2711')}
MODULES = ['build/host/raw','build/host/runner','build/host/direct.so',
           'build/host/lp_lmdb.so','build/host/lp_native.so',
           'build/host/pool/lp_native.so','build/host/pool-mbedtls/lp_native.so']

def dependency_revisions():
    result={}
    for name,(folder,expected) in DEPENDENCIES.items():
        actual=command('git','-C',folder,'rev-parse','HEAD')
        check(actual==expected,f'{name} revision mismatch')
        sp.run(['git','-C',folder,'diff','--exit-code','--quiet','HEAD'],check=True)
        result[name]=actual
    return result

def module_hashes():
    return {p:digest(p) for p in MODULES}

def counts(size):
    nc,nm,nj = SIZES[size]
    ops = dict(contacts=nc//25,messages=nm//25,jobs=nj//25,get=500,phone=300,
               latest20=100,peers20=100,random=4000,random100=40,many100=40,
               seq1000=10,many1000=10,update=100,enqueue=50,react=50)
    for label,n in [('1',100),('20',10),('100',3),('100serial',3),('1000',1)]:
        for op in ('create','edit','delete'):
            ops[op+label]=n
    return ops

def check(ok, detail):
    if not ok:
        raise ValueError(detail)

def command(*args):
    return sp.check_output(args,text=True).strip()

def trials(out,mode,fixture):
    engines,sizes,reps=schedule(3,mode)
    for size in sizes:
        for trial in range(reps):
            for order,engine in enumerate(engines[trial:]+engines[:trial]):
                print(size,trial+1,engine,flush=True)
                with tempfile.TemporaryDirectory(dir=out) as work:
                    db=Path(work)/'db'
                    key=Path(work)/'key'
                    with open(os.open(key,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600),'wb') as f:
                        f.write(os.urandom(32))
                    cmd=['build/host/raw',db,size] if engine=='c' else [
                        'build/host/runner','benchmarks/workloads/bulk.lua',engine,db,size,key]
                    lines=sp.check_output([*cmd,fixture],text=True,timeout=1200).splitlines()
                    check(lines.pop()=='PASS',engine)
                    mem=lines.pop().split(',')
                    check(mem[0]=='MEM' and len(mem)==5,mem)
                    tree=[0]*3
                    if engine in ENGINES[4:]:
                        line=lines.pop().split()
                        check(line[0]=='TREE' and len(line)==4,line)
                        tree=list(map(int,line[1:]))
                    check(len(lines)==len(counts(size)),lines)
                    for line in lines:
                        tag,name,*values=line.split(',')
                        check(tag=='TIME' and len(values)==6,line)
                        yield [size,trial+1,order+1,engine,name,*values,*mem[1:],db.stat().st_size,*tree]

def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def source_hashes():
    paths=sorted(set(Path('benchmarks/workloads').glob('*')) |
                 set(Path('native').glob('*.c')) | set(Path('native').glob('*.h')) |
                 set(Path('native').glob('*.inc')) | set(Path('persist').rglob('*.lua')) |
                 set(map(Path,['platform/host/build.sh','platform/host/env.sh',
                               'platform/host/binding.c','benchmarks/run.py'])))
    return {str(p):digest(p) for p in paths if p.is_file()}

def main(mode):
    out=Path('build/benchmarks')/mode
    out.mkdir(exist_ok=True,parents=True)
    fixture=out/'bodies'
    rand=random.Random(732)
    fixture.write_bytes(b''.join((rand.randbytes(96).hex()[:96] if i%4==0 else
        ('Meet at station %d, bring the keys. '%i).ljust(96,' ')).encode() for i in range(64)))
    meta=dict(contract=3,mode=mode,revision=command('git','rev-parse','HEAD'),
              dirty=bool(command('git','status','--porcelain')),os=platform.platform(),
              cpu=command('sysctl','-n','machdep.cpu.brand_string') if sys.platform=='darwin' else platform.machine(),
              python=platform.python_version(),compiler=command(os.environ.get('CC','cc'),'--version').splitlines()[0],
              utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
              libraries={k:command('pkg-config','--modversion',k) for k in ['lua','sqlite3','libzstd','openssl']},
              dependencies=dependency_revisions(),modules=module_hashes(),
              sources=source_hashes(),fixture=digest(fixture))
    partial=out/'trials.partial'
    with partial.open('w') as stream:
        writer=csv.writer(stream,lineterminator='\n')
        writer.writerow(FIELDS)
        for row in trials(out,mode,fixture):
            writer.writerow(row)
            stream.flush()
    check(source_hashes()==meta['sources'] and module_hashes()==meta['modules']
          and dependency_revisions()==meta['dependencies'],'benchmark changed during run')
    meta['sha256']=digest(partial)
    partial.replace(out/'trials.csv')
    (out/'environment.json').write_text(json.dumps(meta,indent=2)+'\n')
if __name__=='__main__':
    main(sys.argv[1])
