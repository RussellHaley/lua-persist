"""Run host verification without inheriting build products or the handset checkout."""
from pathlib import Path
import os, subprocess, tempfile

root=Path(__file__).resolve().parents[1]
def command(*args,cwd=root):
    return subprocess.check_output(args,cwd=cwd,text=True).strip()

if command('git','status','--porcelain'):
    raise SystemExit('Clean verification tests HEAD. Commit intended changes or use a separate clean checkout.')
rev=command('git','rev-parse','HEAD')
env=dict(os.environ,PHONE_ROOT='/nonexistent/disabled',PYTHONDONTWRITEBYTECODE='1')
for key in list(env):
    if key.startswith(('LUA_PATH','LUA_CPATH','LUA_INIT')) or key in ('GIT_DIR','GIT_WORK_TREE','GIT_INDEX_FILE'):
        env.pop(key)
with tempfile.TemporaryDirectory(prefix='lp-verification-') as tmp:
    work=Path(tmp)/'sdk'
    subprocess.run(['git','clone','--quiet','--local',root,work],check=True,env=env)
    if command('git','rev-parse','HEAD',cwd=work)!=rev:
        raise SystemExit('HEAD changed during clone')
    for path in ('build/lmdb','build/study/deps/lz4','build/study/deps/mbedtls'):
        src=root/path
        if (src/'.git').is_dir():
            (work/path).parent.mkdir(parents=True,exist_ok=True)
            subprocess.run(['git','clone','--quiet','--local',src,work/path],check=True,env=env)
    subprocess.run(['make','verify','benchmark-quick','benchmark-sdk'],cwd=work,env=env,
                   timeout=1800,check=True)
    changes=command('git','status','--porcelain',cwd=work)
    if changes:
        raise SystemExit('Unexpected working tree changes in clean checkout\n'+changes)
    print('PASS clean checkout',rev)
