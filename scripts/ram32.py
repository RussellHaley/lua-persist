"""Encrypted host comparisons, profile checks and recovery from the SDK root."""
import csv,os,shutil,statistics,subprocess,sys,tempfile
from pathlib import Path
import scale
out=Path('build/ram32').resolve()
out.mkdir(exist_ok=True)
shutil.copy(scale.out/'runner',out/'runner')
scale.out=out
root=Path('spec/ram32')
def build(name):
    dest=out/name
    for part in ['native','persist']:
        shutil.copytree(part,dest/part,dirs_exist_ok=True)
    # 'both' and 'ramonly' reproduce the previous CLOCK policy.
    if name in ('both','ramonly'):
        subprocess.run(['patch','-E','-f','-s','-F','0','-p0','-i',(root/'clock.patch').resolve()],cwd=dest,check=True)
    if name in ('prior','ramonly','cap'):
        patch=root/('base.patch' if name!='ramonly' else 'scratch.patch')
        subprocess.run(['patch','-E','-f','-s','-F','0','-p0','-i',patch.resolve()],cwd=dest,check=True)
    if name not in ('prior','cap','scrub'):
        t=dest/'native/tree.c'
        code=t.read_text()
        if name=='probe':
            code+='\n'+(root/'probe.inc').read_text()
            mod=dest/'native/lp_native.c'
            src=mod.read_text().replace('int luaopen_lp_native(lua_State *L) {','''
extern int ram_matches(int);
extern int ram_empty(void);
static int marker(lua_State *L) {lua_pushinteger(L,ram_matches(luaL_checkinteger(L,1))); return 1;}
static int empty(lua_State *L) {lua_pushboolean(L,ram_empty()); return 1;}
int luaopen_lp_native(lua_State *L) {''')
            mod.write_text(src.replace('lua_pushcfunction(L,now);','''lua_pushcfunction(L,marker); lua_setfield(L,-2,"marker");
    lua_pushcfunction(L,empty); lua_setfield(L,-2,"empty");
    lua_pushcfunction(L,now);'''))
        flags='#define LP_INTERNAL_RAM32\n#define LP_RAM32_HOST_TEST\n'
        t.write_text(flags+code)
        mod=dest/'native/lp_native.c'
        mod.write_text(flags+mod.read_text())
    scale.build(name,dest)
def test(stage,tmp):
    print(stage,flush=True)
    def call(spec,name,*args,code=0):
        msg=scale.run(stage,spec,tmp/name,*args,code=code)
        assert code or 'PASS' in msg
        if msg: print(msg,flush=True)
    call(root/'check.lua','pool')
    if stage=='probe':
        call(root/'lifetime.lua','lifetime')
        call('spec/sdk/retire.lua','retirement','lab')
        call('spec/sdk/security.lua','private','lab')
    call('spec/checked/close.lua','close')
    def check(phase,code=0):
        call('spec/scale/check.lua','cycle',phase,code=code)
    path=tmp/'cycle'
    for phase in ['cycle','full']:
        check(phase)
        path.unlink()
    check('seed')
    original=path.read_bytes()
    for slots in [[0,1],[2,11,20],[29,38,47]]:
        bad=bytearray(original)
        for slot in slots:bad[slot*512+32]^=1
        path.write_bytes(bad)
        check('damage')
    for hook,code,phase in [('LP_STOP_PAGES',81,'before'),('LP_STOP_ROOT',82,'after')]:
        path.write_bytes(original)
        os.environ[hook]='1'
        try:check('update',code)
        finally:del os.environ[hook]
        check(phase)
if 'check' in sys.argv:
    for stage in sys.argv[2:] or ['probe','both','read']:
        build(stage)
        with tempfile.TemporaryDirectory(dir=out) as tmp:test(stage,Path(tmp))
    sys.exit()
names=['prior','scrub','cap','ramonly','both','read']
for name in names:build(name)
source=Path('spec/cache-study.lua').read_text().replace('encryption={keyFile=key}','encryption={keyRef=require("lab").issue(1)},largeVolume=true')
source=source.replace('    local after=d.env:metrics()', '''    local after=d.env:metrics()
    local start=clock_ns()
    d:cacheLimit(limit,true)
    local elapsed=clock_ns()-start
    print("PURGE,"..elapsed..","..(after.bytes-before.bytes))''')
source=source.replace('d:close()','assert(d:syncAndClose())')
source=source.replace('phase("update",100', """math.randomseed(41723)
phase("random",4000,function() return math.random(n) end)
phase("sequential",4000,function(i) return i end)

for i=1,200 do
    local id=1+(i*7919)%n
    local t=clock_ns()
    local r=c:where("stamp",id):first()
    record_time(i,clock_ns()-t)
    assert(r and r.id==id)
end
finish_time("index",200)
d:cacheLimit(limit,true)
phase("update",100""")
spec=out/'mixed.lua'
spec.write_text(source)
with tempfile.TemporaryDirectory(dir=out) as tmp:
    seed=Path(tmp)/'seed'
    run=scale.run
    run('prior',spec,seed,'prior','seed','256')
    path=Path(tmp)/'copy'
    with (out/'mixed.csv').open('w') as f:
        w=csv.writer(f)
        w.writerow('trial variant phase count total_ns p50 p95 max purge_ns written reads hits pages cache native_peak rss lua_peak sqlite dirty logical allocated'.split())
        for i in range(1 if 'pilot' in sys.argv else 24):
            k=i%len(names)
            order=names[k:]+names[:k]
            for name in order:
                shutil.copyfile(seed,path)
                limit='256' if name in ['prior','scrub'] else '32'
                lines=run(name,spec,path,name,'measure',limit).splitlines()
                assert lines.pop()=='PASS' and len(lines)==29
                stat=path.stat()
                for j in range(0,29):
                    if not lines[j].startswith('TIME,'):continue
                    values=lines[j].split(',')[1:]
                    if values[0]=='index': values+=['']*11
                    else:values+=sum([x.split(',')[1:] for x in lines[j+1:j+4]],[])
                    assert len(values)==17
                    w.writerow([i+1,name,*values,stat.st_size,stat.st_blocks*512])
                f.flush()
            print('PASS',i+1,flush=True)
