"""Matched host contract v2. Run from SDK root. No reusable keys or databases."""
import csv, datetime, hashlib, json, os, platform, random, subprocess as sp, sys, tempfile
from pathlib import Path

ENGINES = ['c','lua','sqlite','lmdb','compact','lz4','aes']
SIZES = {'small':(100,1000,100),'base':(1000,10000,1000),
         'large':(10000,100000,100000),'million':(1000,1000000,1000)}
MODES = {'quick':(['small'],1),'full':(['base','large'],7),'scale':(['million'],1)}
FIELDS = 'size trial order engine operation n total_ns p50_ns p95_ns p99_ns max_ns rss_bytes lua_bytes sqlite_bytes dirty_pages file_bytes workspace native_written native_peak'.split()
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
    sizes,reps=MODES[mode]
    for size in sizes:
        for trial in range(reps):
            for order,engine in enumerate(ENGINES[trial:]+ENGINES[:trial]):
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

def main(mode):
    out=Path('build/benchmarks')/mode
    out.mkdir(exist_ok=True,parents=True)
    fixture=out/'bodies'
    rand=random.Random(732)
    fixture.write_bytes(b''.join((rand.randbytes(96).hex()[:96] if i%4==0 else
        ('Meet at station %d, bring the keys. '%i).ljust(96,' ')).encode() for i in range(64)))
    paths=sorted(Path('benchmarks/workloads').glob('*'))+[Path('platform/host/build.sh'),Path('platform/host/binding.c'),Path(__file__)]
    source=lambda:{str(p.relative_to(Path.cwd()) if p.is_absolute() else p):digest(p) for p in paths}
    meta=dict(contract=2,mode=mode,revision=command('git','rev-parse','HEAD'),
              dirty=bool(command('git','status','--porcelain')),os=platform.platform(),
              cpu=command('sysctl','-n','machdep.cpu.brand_string') if sys.platform=='darwin' else platform.machine(),
              python=platform.python_version(),compiler=command(os.environ.get('CC','cc'),'--version').splitlines()[0],
              utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
              libraries={k:command('pkg-config','--modversion',k) for k in ['lua','sqlite3','libzstd','openssl']},
              sources=source(),fixture=digest(fixture))
    partial=out/'trials.partial'
    with partial.open('w') as stream:
        writer=csv.writer(stream,lineterminator='\n')
        writer.writerow(FIELDS)
        for row in trials(out,mode,fixture):
            writer.writerow(row)
            stream.flush()
    check(source()==meta['sources'],'benchmark changed during run')
    meta['sha256']=digest(partial)
    partial.replace(out/'trials.csv')
    (out/'environment.json').write_text(json.dumps(meta,indent=2)+'\n')
if __name__=='__main__':
    main(sys.argv[1])
