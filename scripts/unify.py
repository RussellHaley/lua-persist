"""Run at SDK root after building the host native and transform dependencies."""
import scale,sys,shutil,tempfile,csv,subprocess
from pathlib import Path
out=Path('build/unify').resolve()
out.mkdir(exist_ok=True)
shutil.copy(scale.out/'runner',out/'runner')
scale.out=out
run=scale.run
names=['base','wide','delta','metadata','idle','final']
def build(name):
    step=out/name
    step.mkdir(exist_ok=True)
    if name=='final':
        for folder in ['native','persist']:
            shutil.copytree(folder,step/folder,dirs_exist_ok=True)
    else:
        from history import stage_reference
        stage_reference(step)
        subprocess.run(['patch','-E','-f','-s','-F','0','-p0','-i',Path('spec/unify',name+'.patch').resolve()],cwd=step,check=True)
    scale.build(name,step)
if sys.argv[1]=='build':
    build(sys.argv[2])
    sys.exit()
if sys.argv[1]=='replay':
    for name in ['base']+names[2:]:build(name)
    sys.exit()
def stage(name):return 'base' if name=='wide' else name
with tempfile.TemporaryDirectory(dir=out) as tmp:
    tmp=Path(tmp)
    task=sys.argv[1]
    if task=='check':
        print(run('final','spec/unify/check.lua',tmp/'db',*sys.argv[2:]))
        sys.exit()
    if task=='pilot':names=sys.argv[2:]
    spec=tmp/'mixed.lua'
    src=Path('spec/cache-study.lua').read_text().replace('encryption={keyFile=key}','encryption={keyRef=require("lab").issue(1)},largeVolume=key~="base" and key~="final" or nil')
    src=src.replace('usage(0,after.peakPages)','usage(0,after.peakPages) print("IO,"..(after.bytes-before.bytes))')
    spec.write_text(src)
    def call(name,path,phase):
        return run(stage(name),spec,path,name,phase,'256')
    for name in names:
        call(name,tmp/name,'seed')
        print(name,(tmp/name).stat().st_size,flush=True)
    with (out/(task+'.csv')).open('w') as f:
        w=csv.writer(f)
        w.writerow('trial format phase n total_ns p50_ns p95_ns max_ns reads hits pages cache_bytes native_peak rss lua_peak sqlite dirty written disk'.split())
        for i in range(1 if task=='pilot' else 12):
            for name in names[i%len(names):]+names[:i%len(names)]:
                shutil.copyfile(tmp/name,tmp/'run')
                lines=call(name,tmp/'run','measure').splitlines()
                assert lines.pop()=='PASS' and len(lines)==20
                for k in range(0,20,4):
                    w.writerow([i+1,name]+sum([x.split(',')[1:] for x in lines[k:k+4]],[])+[(tmp/name).stat().st_size])
                f.flush()
            print('PASS',i+1,flush=True)
