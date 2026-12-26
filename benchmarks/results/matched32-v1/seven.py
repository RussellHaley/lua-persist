"""Balanced, sequential, fresh-process trials with the original handset fixtures."""
from pathlib import Path
import random,os,csv, subprocess, tempfile, sys
root=Path(__file__).resolve().parents[2]
engines=['c','lua','sqlite','lmdb','compact','lz4','aes']
phase=sys.argv[1]
assert phase in ['before','after','reads','window','compare','bulk','media']
workload='spec/seven/workload.lua'
if phase in ('bulk','media'):
    code=(root/workload).read_text()
    a=code.index('        db:transaction(function()',code.index('    seed=function',code.index('local persist=')))
    b=code.index('        if kind=="jobs" then react()',a)
    code=code[:a]+(root/'spec/footprint/seed.lua').read_text()+code[b:]
    code=code.replace("    local bytes,workspace=0,0","    local bytes,workspace,native=0,0,0").replace("bytes=bytes+m.bytes","bytes=bytes+m.bytes native=math.max(native,m.nativePeak)").replace('print("TREE",workspace,bytes)','print("TREE",workspace,bytes,native)').replace("        db:close()", "        if tree then assert(db:syncAndClose()) else db:close() end").replace("./build/seven/","./build/matched32.CyU4zA/")
    code=code.replace('local engine,path,scale=', 'if arg[1]=="aes" then package.cpath="./build/matched32.CyU4zA/pool/?.so;"..package.cpath end\nlocal engine,path,scale=')
    code=code.replace('        db=persist.open(path,opts)',"""        db=persist.open(path,opts)
        if engine=="aes" then
            assert(require("lp_native").internalCacheLimit==32)
            assert(db:cacheStats().cacheLimit==32 and db:capabilities().limits.dirtyPages==34)
        end""")
    code=code.replace('timed("update",100',"""local state=73421
timed("random",4000,function()
    state=(state*1664525+1013904223)&0xffffffff
    local k=1+((state*nm)>>32)
    check(get(k),k)
end)
timed("update",100""")
    workload=f'build/matched32.CyU4zA/{phase}.lua'
    (root/workload).write_text(code.replace('journal=true','journal=true,compactJournal=true'))
fixture=root/'build/matched32.CyU4zA/bodies'
rand=random.Random(732)
fixture.write_bytes(b''.join((rand.randbytes(96).hex()[:96] if i%4==0 else
    ('Meet at station %d, bring the keys. '%i).ljust(96,' ')).encode() for i in range(64)))
for scale in ['base','large']:
    assert scale in ('base','large')
    factor=10 if scale=='large' else 1
    n=dict(contacts=40*factor,messages=400*factor,jobs=40*factor**2,get=500,
           phone=300,latest20=100,peers20=100,random=4000,update=100,enqueue=50,react=50)
    dest=root/f'build/matched32.CyU4zA/{phase}-{scale}.csv'
    with dest.with_suffix('.partial').open('w',newline='') as f:
        writer=csv.writer(f,lineterminator='\n')
        writer.writerow('trial order engine operation n total_ns p50_ns p95_ns max_ns rss_bytes lua_bytes sqlite_bytes tree_dirty_pages map_bytes file_bytes workspace tree_written native_peak'.split())
        for trial in range(7):
            for order,engine in enumerate(engines[trial:]+engines[:trial]):
                with tempfile.TemporaryDirectory(dir=root/'build/five') as work:
                    path=Path(work)/'data'
                    print(scale,trial+1,engine,flush=True)
                    key=Path(work)/'key'
                    key.write_bytes(os.urandom(32))
                    key.chmod(0o600)
                    cmd=['build/matched32.CyU4zA/raw',str(path),scale] if engine=='c' else ['build/five/runner',workload,engine,str(path),scale,str(key)]
                    log=subprocess.check_output([*cmd,str(fixture)],cwd=root,text=True,timeout=300).splitlines()
                    tree=[0,0,0]
                    if engine in engines[4:]: tree=list(map(int,log.pop(-3).split()[1:]))
                    assert log[-1]=='PASS' and log[-2].startswith('MEM,') and len(log)==13
                    usage=list(map(int,log[-2].split(',')[1:]))
                    assert usage[0]>0 and (usage[1]>0)==(engine!='c')
                    assert (usage[2]>0)==(engine in ('c','lua','sqlite'))
                    for line,(op,count) in zip(log,n.items()):
                        tag,name,*stats=line.split(',')
                        assert tag=='TIME' and name==op
                        values=list(map(int,stats))
                        assert len(values)==5 and values[0]==count and 0<values[2]<=values[3]<=values[4]
                        writer.writerow([trial+1,order+1,engine,op,*values,*usage,
                                         256*1024**2 if engine=='lmdb' else 0,path.stat().st_size,*tree])
                    f.flush()
    dest.with_suffix('.partial').replace(dest)
