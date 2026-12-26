"""Isolated encrypted LPS3 experiments. Run at SDK root after scripts/seven.sh bulk."""
import csv,os,shutil,subprocess,sys,tempfile
from pathlib import Path
import scale
host=scale.host
root=Path('spec/memguard')
out=Path('build/memguard').resolve()
out.mkdir(exist_ok=True)
scale.out=out
shutil.copy(host.out/'runner',out/'stock')
def build(name):
    dest=out/name
    for part in ['native','persist']:
        shutil.copytree(Path(part),dest/part,dirs_exist_ok=True)
    # Reconstruct the study before the production purge grew to include scratch.
    subprocess.run(['patch','-E','-f','-s','-F','0','-p0','-i',Path('spec/ram32/base.patch').resolve()],cwd=dest,check=True)
    if name!='heap':
        tree=dest/'native/tree.c'
        source=tree.read_text()
        src='#define LP_PLATFORM_ALLOCATOR\n'
        if name.endswith(('32','48')):src+='#define GROUPS '+str(int(name[-2:])//16-1)+'\n'
        if 'probe' in name:src+='#define PROBE\n'
        src+=source+'\n'+(root/'arena.inc').read_text()
        if 'full' in name:
            src=src.replace('void tree_cache_purge(Tree *t) {','static inline void scrub_frames(Tree *);\nvoid tree_cache_purge(Tree *t) {\n    if (t) scrub_frames(t);')
        tree.write_text(src)
        if 'probe' in name:
            mod=dest/'native/lp_native.c'
            mod.write_text(mod.read_text()+'''
extern int guard_counts(int);
static int marker(lua_State *L) {
    lua_pushinteger(L,guard_counts(luaL_checkinteger(L,1)));
    return 1;
}
''')
            # Fixture exports lp_native methods. Add the marker to the native module only.
            code=mod.read_text().replace('int luaopen_lp_native(lua_State *L) {','static int marker(lua_State *);\nint luaopen_lp_native(lua_State *L) {')
            code=code.replace("lua_pushcfunction(L,now);",'lua_pushcfunction(L,marker); lua_setfield(L,-2,"marker"); lua_pushcfunction(L,now);')
            mod.write_text(code)
    scale.build(name,dest)
def runner():
    s=Path('spec/five/runner.c').read_text()
    (out/'wipe.c').write_text(s[:s.index('static void *track')]+(root/'lua.inc').read_text()+s[s.index('static int clock_ns'):])
    host.cmd('cc','-O2',*host.sanitize,'-Ispec/five',out/'wipe.c',*host.lua('--cflags','--libs'),'-o',out/'wipe')
def run(stage,wipe,*args):
    shutil.copy(out/('wipe' if wipe else 'stock'),out/'runner')
    return scale.run(stage,*args)
runner()
if 'check' in sys.argv:
    for name in ['probe','fullprobe','fullprobe32','fullprobe48']:
        build(name)
        with tempfile.TemporaryDirectory(dir=out) as tmp:
            log=run(name,True,root/'probe.lua',tmp+'/db',name)
            print(name,log,flush=True)
            slots={'fullprobe32':34,'fullprobe48':20}.get(name,48)
            assert 'PASS' in log and f'ARENA,{slots},1' in log
            print(run(name,True,'spec/checked/close.lua',tmp+'/check'),flush=True)
    sys.exit()
sweep='sweep' in sys.argv
for name in (['heap','full','full32','full48'] if sweep else ['heap','arena','full']):build(name)
variants={'baseline':('heap',256,0,False),'cap':('heap',16,0,False),
          'arena':('arena',16,0,False),'purge':('arena',16,100,False),
          'scratch':('full',16,100,False),'lua':('heap',256,0,True),
          'combined':('full',16,100,True),'boundary':('full',16,4000,False),'both':('full',16,4000,True)}
if sweep:
    variants={'baseline':variants['baseline'],'boundary':variants['boundary'],
              '32':('full32',32,4000,False),'48':('full48',48,4000,False)}
spec=out/('sweep.lua' if sweep else 'mixed.lua')
source=Path('spec/cache-study.lua').read_text().replace('encryption={keyFile=key}','encryption={keyRef=require("lab").issue(1)},largeVolume=true')
source=source.replace('local function phase','local interval=tonumber(arg[5])\nlocal function phase')
source=source.replace('        record_time','        if interval>0 and (i%interval==0 or i==count) then d:cacheLimit(limit,true) end\n        record_time')
source=source.replace('usage(0,after.peakPages)','usage(0,after.peakPages) print("IO,"..(after.bytes-before.bytes))')
spec.write_text(source.replace('d:close()','assert(d:syncAndClose())'))
with tempfile.TemporaryDirectory(dir=out) as tmp:
    seed=Path(tmp)/'seed'
    run('heap',False,spec,seed,'base','seed','256','0')
    path=Path(tmp)/'db'
    names=list(variants)
    with (out/('sweep.csv' if sweep else 'mixed.csv')).open('w') as f:
        w=csv.writer(f)
        w.writerow('trial variant phase count ns p50 p95 max reads hits pages cache native_peak rss lua_peak sqlite dirty written logical allocated slots denied'.split())
        for i in range(1 if 'pilot' in sys.argv else (28 if sweep else 27)):
            k=i%len(names)
            for name in names[k:]+names[:k]:
                stage,pages,interval,wipe=variants[name]
                shutil.copyfile(seed,path)
                lines=run(stage,wipe,spec,path,name,'measure',str(pages),str(interval)).splitlines()
                extra=['',''] if stage=='heap' else lines.pop().split(',')[1:]
                assert lines.pop()=='PASS' and len(lines)==20 and extra[-1] in ('','0')
                st=path.stat()
                for j in range(0,20,4):
                    w.writerow([i+1,name]+sum([v.split(',')[1:] for v in lines[j:j+4]],[])+[st.st_size,st.st_blocks*512,*extra])
                f.flush()
            print('PASS',i+1,flush=True)
