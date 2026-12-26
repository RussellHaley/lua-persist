"""Encrypted host controls and fail-stop checks. Run from SDK root on macOS."""
from pathlib import Path
import os,sys,subprocess as sp,tempfile
out=Path('build/handoff').resolve()
sanitize=['-O1','-g','-fsanitize=address,undefined','-fno-omit-frame-pointer'] if os.getenv('LP_SANITIZE')=='1' else []
if sanitize:
    os.environ['UBSAN_OPTIONS']='halt_on_error=1'
    out=out/'sanitize'
    out.mkdir(exist_ok=True)
phone=Path(os.getenv('PHONE_ROOT',Path.home()/'feature-phone/software'))
def cmd(*a):return sp.check_output(a,text=True,timeout=180).strip()
ssl=cmd('brew','--prefix','openssl@3')
zstd=cmd('brew','--prefix','zstd')
lz=Path('build/study/deps/lz4/lib')
def lua(*a):return cmd('pkg-config',*a,'lua').split()
def build(name):
    dest=out/name
    dest.mkdir(exist_ok=True)
    src=Path('build/handoff',name,'native').resolve()
    args=['cc','-O2','-Wall','-Wextra','-Werror','-fPIC','-bundle','-undefined','dynamic_lookup',
          *lua('--cflags'),'-I'+str(phone/'third_party/sqlite'),'-I'+str(lz),'-I'+ssl+'/include',
          '-I'+zstd+'/include','-I'+str(src),'-DLP_FRAMES','-DLP_HOST_TRANSFORMS','-DLZ4_MEMORY_USAGE=12',
          src/'tree.c',src/'lp_native.c' if name=='base' else 'spec/handoff/fixture.c',
          lz/'lz4.c','build/sql-kv.o','build/sql-vfs.o','-L'+ssl+'/lib','-L'+zstd+'/lib','-lcrypto','-lzstd']
    cmd(*args,*sanitize,'-o',dest/'lp_native.so')
    if name!='base' and not (dest/'lab.so').exists(): (dest/'lab.so').symlink_to('lp_native.so')
def run(stage,spec,*args,code=0):
    r,w=os.pipe()
    os.write(w,secrets)
    os.close(w)
    sdk=Path('build/handoff',stage).resolve()
    env=dict(os.environ,LP_TEST_FD=str(r),LUA_CPATH=str(out/stage/'?.so'),
             LUA_PATH=str(sdk/'?.lua')+';'+str(sdk/'?/init.lua'))
    try:
        p=sp.run([out/'runner',spec,*args],pass_fds=(r,),env=env,text=True,capture_output=True,timeout=180)
    finally: os.close(r)
    assert p.returncode==code,(stage,spec,args,p.returncode,p.stdout,p.stderr)
    return p.stdout.strip()
def rotate(stage,tmp):
    def call(phase,*args):return run(stage,'spec/handoff/key.lua',tmp,phase,*args)
    print(call('checks'),flush=True)
    for stop in ['batch','verified','prepared','activated','durable','retired']:
        test=tmp/stop
        test.mkdir()
        def invoke(phase,code=0):return run(stage,'spec/handoff/key.lua',test,phase,code=code)
        invoke('create')
        invoke(stop,83)
        invoke('old' if stop in ('batch','verified','prepared') else 'new')
        if stop in ('batch','verified','prepared'):invoke('resume')
        invoke('new')
        print('PASS rotation',stop,flush=True)
if __name__=='__main__':
    stage=sys.argv[1]
    cmd('cc','-O2',*sanitize,'spec/five/runner.c',*lua('--cflags','--libs'),'-o',out/'runner')
    secrets=os.urandom(96)
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        tmp=Path(tmp)
        build(stage)
        rotate(stage,tmp)
        if stage>='h10':print(run(stage,'spec/handoff/errors.lua',tmp))
        if stage>='h11':print(run(stage,'spec/handoff/layout.lua',tmp))
        if stage>='h12':
            for backend in ['', 'protected','memory','file','sqlite','mapped']:
                print(backend or 'opaque',run(stage,'spec/handoff/writer.lua',tmp/('writer-'+backend),*([backend] if backend else [])))
