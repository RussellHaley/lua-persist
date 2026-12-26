"""Run after native.sh, transforms.sh and unify.py build base."""
from pathlib import Path
import itertools,os,shutil,subprocess,tempfile,sys,csv,statistics
import scale
out=Path('build/final-pass.Ptahd0').resolve()
out.mkdir(exist_ok=True)
shutil.copy(scale.out/'runner',out/'runner')
scale.out=out
def build(name):
    dest=out/name
    for folder in ['native','persist']:
        shutil.copytree(folder,dest/folder,dirs_exist_ok=True)
    if name=='before':
        subprocess.run(['patch','-E','-f','-s','-F','0','-p0','-i',Path('spec/checked/base.patch').resolve()],cwd=dest,check=True)
    if name=='fault':
        src=dest/'native/tree.c'
        src.write_text(Path('spec/checked/fault.inc').read_text()+src.read_text())
    scale.build(name,dest)
build('after')
def check(tmp):
    build('fault')
    print(scale.run('after','spec/checked/close.lua',tmp/'db'))
    for mode,masks in [('tree',[1,4,5]),('mapped',range(1,8))]:
        for bits in [0,*masks]:
            os.environ['LP_TEST_CLOSE']=str(bits)
            try:scale.run('fault','spec/checked/fault.lua',tmp/mode,mode,str(bits))
            finally:del os.environ['LP_TEST_CLOSE']
        print('PASS',mode,'file fault masks',list(masks))
    print(scale.run('after','spec/tune/contracts.lua',tmp/'contracts'))
    src=tmp/'source'
    scale.run('../unify/base','spec/unify/check.lua',src,'seed','100')
    old=src.read_bytes()
    for hook,status,phase in [('LP_STOP_PAGES',81,'before'),('LP_STOP_ROOT',82,'after')]:
        os.environ[hook]='1'
        try:scale.run('after','spec/tune/activation.lua',src,'start',code=status)
        finally:del os.environ[hook]
        for step in [phase,'verify']:
            print(scale.run('after','spec/tune/activation.lua',src,step,'0'))
            assert src.read_bytes()==old
        for bits in ['1','4','5']:
            os.environ['LP_TEST_CLOSE']=bits
            try:
                result=scale.run('fault','spec/tune/activation.lua',src,'verify',bits)
                assert 'publication withheld' in result and src.read_bytes()==old
            finally:del os.environ['LP_TEST_CLOSE']
        print('PASS failed destination close, source unchanged')
        print(scale.run('after','spec/tune/activation.lua',src,'verify','0'))
        (tmp/'source.new').unlink()
with tempfile.TemporaryDirectory(dir=out) as tmp:
    tmp=Path(tmp)
    if 'bench' not in sys.argv:check(tmp)

def bench(tmp):
    build('before')
    spec=tmp/'mixed.lua'
    source=Path('spec/cache-study.lua').read_text().replace('encryption={keyFile=key}','encryption={keyRef=require("lab").issue(1)},largeVolume=true')
    source=source.replace('usage(0,after.peakPages)','usage(0,after.peakPages) print("IO,"..(after.bytes-before.bytes)..","..(after.syncs-before.syncs))')
    prefix,reopen=source.split('\nd:close()\nd=persist.open(path,opts)')
    spec.write_text(prefix+'''
local function finish(i)
    local start=clock_ns()
    if key~="after" then d:close() else assert(d:syncAndClose()) end
    record_time(i,clock_ns()-start)
end
finish(1)
finish_time("post_update",1)
for i=1,50 do
    local start=clock_ns()
    d=persist.open(path,opts)'''+reopen.split('\nd:close()')[0]+'''
    local verified=clock_ns()-start
    finish(i)
    print("REOPEN,"..verified)
end
finish_time("verified_close",50)
usage(0,0)
print("PASS")
''')
    seed=tmp/'seed'
    scale.run('before',spec,seed,'before','seed','256')
    path=tmp/'copy'
    with (out/'mixed.csv').open('w') as f,(out/'close.csv').open('w') as g:
        mixed,close=csv.writer(f),csv.writer(g)
        mixed.writerow('trial build phase count ns p50 p95 max reads hits pages cache native_peak rss lua_peak sqlite dirty written syncs'.split())
        close.writerow('trial build post_ns reopen_verify_ns close_p50 close_p95 close_max rss lua_peak logical allocated'.split())
        orders=list(itertools.permutations(['before','ordinary','after']))
        for i in range(30):
            for name in orders[i%len(orders)]:
                shutil.copyfile(seed,path)
                lines=scale.run('before' if name=='before' else 'after',spec,path,name,'measure','256').splitlines()
                assert lines.pop()=='PASS' and len(lines)==73
                for k in range(0,20,4):
                    mixed.writerow([i+1,name]+sum([x.split(',')[1:] for x in lines[k:k+4]],[]))
                stat=path.stat()
                close.writerow([i+1,name,lines[20].split(',')[3],statistics.median(int(x.split(',')[1]) for x in lines[21:71]),
                    *lines[71].split(',')[4:],*lines[72].split(',')[1:3],stat.st_size,stat.st_blocks*512])
            print('PASS block',i+1,flush=True)
if 'bench' in sys.argv:
    with tempfile.TemporaryDirectory(dir=out) as folder:bench(Path(folder))
