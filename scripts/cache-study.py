"""Run at the SDK root on macOS after scripts/native.sh and scripts/study-deps.sh.
Reconstruct isolated controls from the matching SDK sources and archived deltas."""
import csv,os,subprocess as sp,shutil,tempfile,sys
from pathlib import Path
out=Path("build/cache")
out.mkdir(parents=True,exist_ok=True)
phone=Path(os.getenv('PHONE_ROOT',Path.home()/'feature-phone/software'))
def check(*a):return sp.check_output(a,text=True,timeout=120).strip()
for name in ['base','allocator']:
    folder=out/name
    folder.mkdir(exist_ok=True)
    for pattern in ['*.c','*.inc','*.h']:
        for src in Path('native').glob(pattern):
            shutil.copyfile(src,folder/src.name)
    patch=Path('spec/cache',name+'.patch').resolve()
    check('patch','-s','-f','-F','0','-p0','-d',folder,'-i',patch)
def flags(*a):return check('pkg-config',*a,'lua').split()
check('cc','-O2','spec/five/runner.c',*flags('--cflags','--libs'),'-o',out/'runner')
lz=Path('build/study/deps/lz4/lib')
ssl=check('brew','--prefix','openssl@3')
zstd=check('brew','--prefix','zstd')
cases=[('base',0),('allocator',0),('callbacks',0),('current',16),('current',64),('current',256),('current',512),('current',1024),('current',2048)]
if 'smoke' in sys.argv: cases=cases[:1]
for name in dict(cases):
    src=Path('native') if name=='current' else out/name
    if name=='callbacks': src=out/'allocator'
    (out/name).mkdir(exist_ok=True)
    check('cc','-O2','-Wall','-Wextra','-Werror','-fPIC','-bundle','-undefined','dynamic_lookup',
          *flags('--cflags'),'-I'+str(phone/'third_party/sqlite'),'-I'+str(lz),'-I'+ssl+'/include',
          '-I'+zstd+'/include','-DLP_FRAMES','-DLP_HOST_TRANSFORMS','-DLZ4_MEMORY_USAGE=12',
          src/'tree.c',src/'lp_native.c',
          *(['-DLP_PLATFORM_ALLOCATOR','-I'+str(src),'spec/cache-host.c'] if name=='callbacks' else []),lz/'lz4.c','build/sql-kv.o','build/sql-vfs.o',
          '-L'+ssl+'/lib','-L'+zstd+'/lib','-lcrypto','-lzstd','-o',out/name/'lp_native.so')
with tempfile.TemporaryDirectory(dir=out) as tmp:
    tmp=Path(tmp)
    key=tmp/'key'
    key.touch(mode=0o600)
    key.write_bytes(os.urandom(32))
    def run(name,path,phase,cap):
        os.environ['LUA_CPATH']=str(out/name/'?.so')
        return check(out/'runner','spec/cache-study.lua',path,key,phase,str(cap))
    run('base',tmp/'seed','seed',0)
    print('seed', (tmp/'seed').stat().st_size,flush=True)
    with open(out/('smoke.csv' if len(cases)==1 else 'study.csv'),'w') as f:
        w=csv.writer(f)
        w.writerow('trial variant limit phase n total_ns p50_ns p95_ns max_ns reads hits pages cache_bytes native_peak rss lua_peak sqlite dirty'.split())
        for i in range(len(cases)):
            for name,cap in cases[i:]+cases[:i]:
                shutil.copyfile(tmp/'seed',tmp/'run')
                lines=run(name,tmp/'run','measure',cap).splitlines()
                assert lines.pop()=='PASS' and len(lines)==15
                for j in range(0,len(lines),3):
                    w.writerow([i+1,name,cap]+sum([line.split(',')[1:] for line in lines[j:j+3]],[]))
                f.flush()
            print('PASS',i+1,flush=True)
