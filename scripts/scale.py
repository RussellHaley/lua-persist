"""Apple silicon comparison and dense-volume test. Run at the SDK root."""
import os,sys,shutil,subprocess as sp,tempfile,csv,runpy
from pathlib import Path
import handoff as host
out=Path("build/scale").resolve()
out.mkdir(exist_ok=True,parents=True)
host.out=out
host.secrets=os.urandom(96)
host.cmd('cc','-O2',*host.sanitize,'spec/five/runner.c',*host.lua('--cflags','--libs'),'-o',out/'runner')
def build(name,source=None):
    external=source is not None
    if not external:source=Path(".") if name=='new' else out/'base'
    if name=='base' and not external:
        prior=Path('build/handoff/h12')
        digest=runpy.run_path('scripts/handoff-replay.py')['digest']
        expected=Path('spec/handoff/stages.txt').read_text().splitlines()[0].split()[1]
        if digest(source)!=expected:
            if digest(prior)!=expected:
                sp.run([sys.executable,'scripts/handoff-replay.py'],check=True)
            for folder in ['native','persist']:
                shutil.copytree(prior/folder,source/folder,dirs_exist_ok=True)
            assert digest(source)==expected
    dest=out/name
    dest.mkdir(exist_ok=True)
    if name=='new' and not external:
        for folder in ['native','persist']:
            shutil.copytree(folder,dest/folder,dirs_exist_ok=True)
    src=source/'native'
    host.cmd('cc','-O2','-Wall','-Wextra','-Werror','-fPIC','-bundle','-undefined','dynamic_lookup',
        *host.lua('--cflags'),'-I'+str(host.phone/'third_party/sqlite'),'-I'+str(host.lz),
        '-I'+host.ssl+'/include','-I'+host.zstd+'/include','-I'+str(src),'-DLP_FRAMES',
        '-DLP_HOST_TRANSFORMS','-DLP_CRASH_TEST','-DLZ4_MEMORY_USAGE=12',src/'tree.c','spec/handoff/fixture.c',
        host.lz/'lz4.c','build/sql-kv.o','build/sql-vfs.o','-L'+host.ssl+'/lib','-L'+host.zstd+'/lib',
        '-lcrypto','-lzstd',*host.sanitize,'-o',dest/'lp_native.so')
    if not (dest/'lab.so').exists(): (dest/'lab.so').symlink_to('lp_native.so')
def run(stage,spec,*args,code=0,timeout=240):
    r,w=os.pipe()
    os.write(w,host.secrets)
    os.close(w)
    sdk=out/stage
    env=dict(os.environ,LP_TEST_FD=str(r),LUA_CPATH=str(sdk/'?.so'),
             LUA_PATH=str(sdk/'?.lua')+';'+str(sdk/'?/init.lua'))
    try:
        result=sp.run([out/'runner',spec,*args],pass_fds=(r,),env=env,text=True,capture_output=True,timeout=timeout)
    finally:os.close(r)
    if result.returncode!=code: raise RuntimeError((stage,result.returncode,result.stdout[-500:],result.stderr[-1600:]))
    return result.stdout.strip()
def study(names,tmp):
    spec=tmp/'matched.lua'
    code=Path('spec/cache-study.lua').read_text()
    assert 'encryption={keyFile=key}' in code
    spec.write_text(code.replace('encryption={keyFile=key}','encryption={keyRef=require("lab").issue(1)},largeVolume=key=="large" or nil'))
    def call(name,path,phase):
        return run('base' if name=='original' else 'oldwide',spec,path,name,phase,'256')
    for name in names:
        call(name,tmp/name,'seed')
        print(name,(tmp/name).stat().st_size,flush=True)
    with (out/('pilot.csv' if len(names)==1 else 'mixed.csv')).open('w') as f:
        w=csv.writer(f)
        w.writerow('trial format phase n total_ns p50_ns p95_ns max_ns reads hits pages cache_bytes native_peak rss lua_peak sqlite dirty'.split())
        for i in range(3*len(names)):
            j=i%len(names)
            order=names[j:]+names[:j]
            for name in order:
                shutil.copyfile(tmp/name,tmp/'run')
                lines=call(name,tmp/'run','measure').splitlines()
                assert lines.pop()=='PASS' and len(lines)==15
                for k in range(0,len(lines),3):
                    w.writerow([i+1,name]+sum([x.split(',')[1:] for x in lines[k:k+3]],[]))
                f.flush()
            print('PASS',i+1,flush=True)
if __name__=='__main__':
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        tmp=Path(tmp)
        task=sys.argv[1]
        if task in ('pilot','mixed'):build('base')
        if task=='mixed':
            # Keep the pre-consolidation LPF1 / LPS3 comparison reproducible.
            old=Path('build/unify/base')
            sp.run([sys.executable,'scripts/unify.py','build','base'],check=True)
            for folder in ['native','persist']:
                shutil.copytree(old/folder,out/'oldwide'/folder,dirs_exist_ok=True)
            build('oldwide',old)
        elif task!='pilot':build('new')
        if task=='pilot':study(['original'],tmp)
        elif task=='mixed':study(['original','classic','large'],tmp)
        elif task=='dense':
            if shutil.disk_usage(tmp).free<6*1024**3: raise RuntimeError('insufficient free space')
            build('base')
            with (out/'dense.csv').open('w') as f:
                w=csv.writer(f)
                w.writerow('format trial phase rows total_ns file live previous metadata native_peak native_live cache_pages written reads syncs rss lua_peak sqlite dirty p50_ns p95_ns max_ns'.split())
                def dense(stage,phase,n,prior,trial,cache=256):
                    path=tmp/stage
                    lines=run(stage,'spec/scale/dense.lua',path,phase,str(n),str(prior),str(cache),timeout=300).splitlines()
                    assert lines.pop()=='PASS'
                    timing=['0','0','0','0']
                    for line in lines:
                        items=line.split(',')
                        if items[0]=='TIME':timing=items[3:]
                        if items[0]=='RESULT':
                            data=items[1:]
                            if timing[0]!='0':data[2]=timing[0]
                        if items[0]=='MEM':
                            w.writerow([stage if cache==256 else stage+'16',trial]+data+items[1:]+timing[1:])
                            timing=['0','0','0','0']
                    f.flush()
                    print('PASS',stage,phase,n,trial,path.stat().st_size,'bytes',path.stat().st_blocks*512,'allocated',flush=True)
                dense('base','base',3600,0,0)
                for trial in range(1,6):dense('base','base-read',3600,0,trial)
                last=0
                for n in [3600,90000,630000,1260000,1500120]:
                    dense('new','build',n,last,0)
                    for trial in range(1,6):dense('new','read',n,0,trial)
                    last=n
                dense('new','verify',last,0,6)
                for trial in range(1,6):dense('new','read',last,0,trial,16)
                dense('new','overwrite',last,0,7)
        elif task=='check':
            data=tmp/'test'
            def check(phase,code=0):
                msg=run('new','spec/scale/check.lua',data,phase,code=code)
                assert code or 'PASS' in msg
                if msg:print(msg,flush=True)
            check('cycle')
            data.unlink()
            check('full')
            data.unlink()
            check('seed')
            check('invalid')
            original=data.read_bytes()
            for offset in [32,512+32]:
                bad=bytearray(original)
                bad[offset]^=1
                data.write_bytes(bad)
                check('damage')
            # Every reachable directory and map is authenticated. Damage all slots of each family.
            for slots in [[2,11,20],[29,38,47]]:
                bad=bytearray(original)
                for slot in slots:bad[slot*512+32]^=1
                data.write_bytes(bad)
                check('damage')
            bad=bytearray(original)
            for i in range(56*512,len(bad),512):
                if bad[i:i+4]==b'LPD3':bad[i+32]^=1
            data.write_bytes(bad)
            check('damage')
            data.write_bytes(original)
            for point,code,phase in [('LP_STOP_PAGES',81,'before'),('LP_STOP_ROOT',82,'after')]:
                os.environ[point]='1'
                check('update',code)
                del os.environ[point]
                check(phase)
