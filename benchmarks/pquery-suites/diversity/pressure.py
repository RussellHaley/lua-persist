"""Replay stripped bytecode with a hard Lua heap cap or a metered NuttX simulator."""
from run import (SDK, HERE, NATIVE, PROFILES, SIZES, WORK, check_output, compile_tools,
                 invoke, clone, sha, verify, save)
import argparse, csv, json, subprocess, tempfile, sys, shutil
from pathlib import Path
sys.path.insert(0,str(SDK/'scripts'))
import package07
LIMIT=512*1024
def chunks(tmp,handset,sim):
    if sim:
        lua=handset/'third_party/lua'
        tool=handset/'tools/handset-u5/compile-lua.c'
        src=tmp/'compiler.c'
        original=tool.read_text()
        assert 'write_chunk, NULL, 0' in original
        src.write_text(original.replace('write_chunk, NULL, 0','write_chunk, NULL, 1'))
        binary=tmp/'compiler'
        subprocess.run(['cc','-O2','-std=c11','-DMAKE_LIB','-I',lua,'-I',tool.parent,src,
                        lua/'onelua.c','-lm','-o',binary],check=True)
    root=tmp/'stripped'
    runtime=sorted(package07.select(SDK,'runtime').values())
    files={rel:SDK/rel for rel in runtime}
    files.update({name+'.lua':HERE/(name+'.lua') for name in PROFILES+['run']})
    inventory={}
    for rel,path in files.items():
        dest=root/rel
        dest.parent.mkdir(exist_ok=True,parents=True)
        if sim:dest.write_bytes(subprocess.check_output([binary,'@'+rel],input=path.read_bytes()))
        else:subprocess.run(['luac','-s','-o',dest,path],check=True)
        inventory[rel]=dict(source=sha(path),bytecode=sha(dest),bytes=dest.stat().st_size)
    (root/'inventory').write_text('\n'.join(runtime)+'\n')
    return root,inventory
def simulator(a,tmp,root,folder,m,op,case):
    import pexpect
    mode='write' if len(case)==3 else 'read'
    with tempfile.TemporaryDirectory(dir=tmp) as td:
        store=Path(td)
        clone(folder,store,False)
        shutil.copytree(root/'persist',store/'persist')
        for src,dst in [('inventory','inventory'),('run.lua','probe.lua'),(m['profile']+'.lua','case.lua')]:
            shutil.copyfile(root/src,store/dst)
        (store/'config').write_text('\n'.join([op,str(m['n']),'1',mode,','.join(m['rows'])])+'\n')
        with pexpect.spawn(str(a.sim),cwd=td,encoding='utf8',timeout=120) as proc:
            proc.expect_exact('nsh> ')
            proc.sendline('lp /data/probe.lua')
            proc.expect_exact('nsh> ')
            text=proc.before.replace('\r','')
            proc.sendline('poweroff')
            proc.expect(pexpect.EOF)
        (a.out/(m['profile']+'-'+str(m['n'])+'-'+op+'.log')).write_text(text)
        assert proc.exitstatus==0,text
        phases=['write'] if mode=='write' else ['first','warm']
        return check_output(text,case[1],phases,sim=True)[0]
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--fixtures',required=True,type=Path)
    p.add_argument('--out',required=True,type=Path)
    p.add_argument('--sim',type=Path)
    p.add_argument('--handset',type=Path,default=Path.home()/'feature-phone/software')
    p.add_argument('--sizes',nargs='+',type=int,choices=SIZES,default=SIZES)
    p.add_argument('--datasets',nargs='+',choices=PROFILES,default=PROFILES)
    p.add_argument('--only',nargs='+')
    a=p.parse_args()
    if a.sim:a.sim=a.sim.resolve()
    a.out.mkdir(parents=True,exist_ok=False)
    with tempfile.TemporaryDirectory() as td,(a.out/'samples.csv').open('w') as raw:
        tmp=Path(td)
        root,inventory=chunks(tmp,a.handset.resolve(),a.sim)
        if not a.sim:compile_tools(tmp)
        meta=dict(chunks=inventory,fixtures={},limit_B=None if a.sim else LIMIT,driver=sha(Path(__file__)),
                  bindings={'nuttx':sha(a.sim)} if a.sim else {arm:sha(lib/'lp_native.so') for arm,lib in NATIVE.items()})
        w=csv.DictWriter(raw,fieldnames=['dataset','size','case','arm','cap_pass','phase',*WORK],extrasaction='ignore')
        w.writeheader()
        for size in a.sizes:
            for dataset in a.datasets:
                folder=a.fixtures.resolve()/dataset/str(size)
                m=verify(folder)
                meta['fixtures'][dataset+'/'+str(size)]=sha(folder/'manifest.json')
                for op,case in json.loads((folder/'cases.json').read_text()).items():
                    if a.only and op not in a.only:continue
                    for arm in (['nuttx'] if a.sim else NATIVE):
                        status='uncapped' if a.sim else 'yes'
                        if a.sim:data=simulator(a,tmp,root,folder,m,op,case)
                        else:
                            try:data=invoke(folder,m,op,case,arm,1,tmp,LIMIT,root)[0]
                            except RuntimeError as exc:
                                if 'memory' not in str(exc).lower():raise
                                status='no'
                                with (a.out/'cap-errors.log').open('a') as log:print(size,dataset,op,arm,exc,file=log)
                                # Diagnose the actual peak on a fresh copy, preserving the original failure.
                                data=invoke(folder,m,op,case,arm,1,tmp,32*1024*1024,root)[0]
                        for item in data:w.writerow(dict(dataset=dataset,size=size,case=op,arm=arm,cap_pass=status,**item))
                        raw.flush()
                        print(size,dataset,op,arm,status,max(r['peak_B'] for r in data),flush=True)
                assert verify(folder)==m
        save(a.out/'manifest.json',meta)
if __name__=='__main__':main()
