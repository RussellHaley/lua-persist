"""Historical engine revisions run from private copies, never patch the checkout."""
from pathlib import Path
import sys,subprocess,shutil,tempfile,os
root=Path(__file__).resolve().parents[1]
out=root/'build/seven'
for phase in sys.argv[1:] or ['before','after','reads']:
    assert phase in ('before','after','reads','window','compat')
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        src=Path(tmp)
        for f in ('scripts','native','persist','spec'):
            shutil.copytree(root/f,src/f)
        (src/'build/study').mkdir(parents=True)
        for dep in ('study/deps','lmdb'):
            (src/'build'/dep).symlink_to(root/'build'/dep)
        rev=phase if phase!='compat' else 'before'
        subprocess.run(['patch','-s','-p1','-i',str(root/'spec/seven/versions'/f'{rev}.patch')],cwd=src,check=True,timeout=15)
        if phase=='compat':
            for cmd in ('native','transforms'):
                subprocess.run(['bash',f'scripts/{cmd}.sh'],cwd=src,check=True,timeout=120)
            for mode in ('pack','lz4'):
                for encrypted in (False,True):
                    key=src/'key'
                    key.write_bytes(os.urandom(32))
                    key.chmod(0o600)
                    db=src/'db'
                    for work,action in ((src,'seed'),(root,'before'),(root,'update'),(src,'after')):
                        env=dict(os.environ,LUA_CPATH=str(work/'build/study/?.so')+';;')
                        args=['lua','spec/study/secure.lua',mode,str(db),action]
                        if encrypted: args.append(str(key))
                        subprocess.run(args,cwd=work,env=env,check=True,timeout=30)
                    db.unlink()
        else:
            subprocess.run(['bash','scripts/seven.sh',phase],cwd=src,check=True,timeout=900)
            shutil.copyfile(src/'build/seven'/f'{phase}.csv',out/f'{phase}.csv')
