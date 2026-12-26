"""Run from the RC3 SDK root after staging the storage study dependencies."""
import csv,os,random,subprocess as sp,shutil,tempfile,sys
from pathlib import Path
out=Path("build/crypto-study")
out.mkdir(parents=True,exist_ok=True)
core=out/"native"
shutil.copytree("native",core,dirs_exist_ok=True)
src=core/"frames.inc"
s=src.read_text()
# Only the disposable build uses the host key loader for both libraries.
a=s.index("#ifdef LP_HOST_TRANSFORMS",s.index("    if (keyfile)"))
b=s.index("#elif defined(LP_STM32_LAB)",a)
host=s[a:s.index("        f->sealed=1;",a)].split('\n',1)[1]
s=s[:a]+host+'''#ifdef LP_MBED_SIM
        if (mbedtls_gcm_setkey(&f->gcm,MBEDTLS_CIPHER_ID_AES,f->key,256)) goto fail;
#endif
        f->sealed=1;
'''+s[s.index('    }\n    return f;',b):]
# Omit Zstandard from both adapters. The OpenSSL control keeps its original RNG.
s=s.replace('#ifdef LP_HOST_TRANSFORMS','#ifdef STUDY_ZSTD')
s=s.replace('int length) {\n#ifdef STUDY_ZSTD','int length) {\n#ifdef LP_HOST_TRANSFORMS')
s=s.replace('    int ok=(!enc || RAND_bytes(h+16,12)==1) &&','''#ifdef SAME_RANDOM
    extern int CCRandomGenerateBytes(void *,size_t);
    int ok=(!enc || !CCRandomGenerateBytes(h+16,12)) &&
#else
    int ok=(!enc || RAND_bytes(h+16,12)==1) &&
#endif''')
s=s.replace('defined(LP_MBED_SIM) && defined(CONFIG_ARCH_SIM) && defined(CONFIG_HOST_MACOS)','defined(LP_MBED_SIM)')
assert s.count("mbedtls_gcm_setkey")==1 and s.count("RAND_bytes")==1
src.write_text(s)
tree=core/'tree.c'
tree.write_text(tree.read_text().replace('#include <zstd.h>',''))
phone=Path(os.getenv('PHONE_ROOT',Path.home()/'feature-phone/software'))
deps=Path('build/study/deps')
mb=deps/'mbedtls'
ssl=sp.check_output(['brew','--prefix','openssl@3'],text=True).strip()
def flags(*args):return sp.check_output(['pkg-config',*args,'lua'],text=True).split()
def call(*args):sp.run(args,check=True,timeout=120)
call('cc','-O2','spec/five/runner.c',*flags('--cflags','--libs'),'-o',out/'runner')
common=['cc','-O2','-fPIC','-bundle','-undefined','dynamic_lookup',*flags('--cflags'),'-I'+str(phone/'third_party/sqlite'),'-I'+str(deps/'lz4/lib'),'-I'+str(core),'-DLP_FRAMES','-DLZ4_MEMORY_USAGE=12',tree,core/'lp_native.c',deps/'lz4/lib/lz4.c','build/sql-kv.o','build/sql-vfs.o']
for mode in ['openssl','matched','mbed']:
    dest=out/mode
    dest.mkdir(exist_ok=True)
    if mode=='mbed':
        opt=['-DLP_MBED_SIM','-DMBEDTLS_CONFIG_FILE="lp_mbed_config.h"','-I'+str(mb/'include'),'-I'+str(mb/'library')]+[mb/'library'/(x+'.c') for x in ['aes','gcm','block_cipher','constant_time','platform_util']]
    else:
        opt=['-DLP_HOST_TRANSFORMS','-I'+ssl+'/include','-L'+ssl+'/lib','-lcrypto']+(['-DSAME_RANDOM'] if mode=='matched' else [])
    call(*common,*opt,'-o',dest/'lp_native.so')
    print(sp.check_output(['otool','-L',dest/'lp_native.so'],text=True),flush=True)
code=Path('spec/seven/workload.lua').read_text()
a=code.index('        db:transaction(function()',code.index('    seed=function',code.index('local persist=')))
b=code.index('        if kind=="jobs" then react()',a)
code=code[:a]+Path('spec/footprint/seed.lua').read_text()+code[b:]
lines=code.replace('journal=true','journal=true,compactJournal=true').splitlines()
lines[1]='package.cpath=assert(os.getenv("LUA_CPATH"))'
(out/'work.lua').write_text('\n'.join(lines)+'\n')
rand=random.Random(732)
fixture=out/'bodies'
fixture.write_bytes(b''.join((rand.randbytes(96).hex()[:96] if i%4==0 else
    ('Meet at station %d, bring the keys. '%i).ljust(96,' ')).encode() for i in range(64)))
def run(mode,script,*args,fail=False):
    proc=sp.run([out/'runner',script,*args],capture_output=True,text=True,timeout=60,
        env=dict(os.environ,LUA_CPATH=str(out/mode/'?.so')))
    if fail:
        assert proc.returncode==1 and 'PERSIST.TREE_OPEN' in proc.stderr,proc
    elif proc.returncode: raise RuntimeError(proc.stderr)
    return proc.stdout.splitlines()
def key(f):f.write_bytes(os.urandom(32));f.chmod(0o600);return f
for x,y in [('openssl','mbed'),('mbed','openssl')]:
    with tempfile.TemporaryDirectory(dir=out) as td:
        db=Path(td)/'db'
        k=key(Path(td)/'secret')
        for m,phase in [(x,'seed'),(y,'before'),(y,'update'),(x,'after')]:
            assert 'PASS '+phase in run(m,'spec/study/secure.lua','lz4',db,phase,k)
        for m in (x,y):
            run(m,'spec/study/secure.lua','lz4',db,'after',key(Path(td)/'wrong'),fail=True)
        print('PASS cross-open, update and wrong-key rejection',x,y,flush=True)
cases=[('openssl','aes'),('matched','aes'),('mbed','aes'),('openssl','lz4'),('mbed','lz4')]
with (out/'crypto.csv').open('w') as f:
    w=csv.writer(f)
    w.writerow('trial order library mode operation n total_ns p50_ns p95_ns max_ns rss_bytes lua_bytes sqlite_bytes tree_dirty_pages file_bytes workspace tree_written'.split())
    for trial in range(10):
        for order,(mode,e) in enumerate(cases[trial%5:]+cases[:trial%5]):
            with tempfile.TemporaryDirectory(dir=out) as td:
                db=Path(td)/'db'
                log=run(mode,out/'work.lua',e,db,'base',key(Path(td)/'key'),fixture)
                info=log.pop(-3).split()[1:]
                assert log.pop()=='PASS'
                mem=log.pop().split(',')[1:]
                assert len(log)==10
                for line in log:w.writerow([trial+1,order+1,mode,e,*line.split(',')[1:],*mem,db.stat().st_size,*info])
                f.flush()
        print('PASS round',trial+1,flush=True)
