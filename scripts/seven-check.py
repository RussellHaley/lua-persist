import os,subprocess,tempfile
from pathlib import Path
with tempfile.TemporaryDirectory() as tmp:
    home=Path(tmp)
    subprocess.run(['build/study/runner','spec/sdk/contract.lua','tree',str(home/'sdk'),'binary'],
        check=True,timeout=30,env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1'))
    subprocess.run(['build/study/runner','spec/memory/check.lua','tree',str(home/'memory')],
        check=True,timeout=30,env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1'))
    for fixture,opts in [('layout',['lz4']),('count',['binary','lz4'])]:
        subprocess.run(['build/study/runner',f'spec/cost/{fixture}.lua','tree',str(home/fixture),*opts],
            check=True,timeout=30,env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1'))
    key=home/'lookup.key'
    key.write_bytes(os.urandom(32))
    key.chmod(0o600)
    subprocess.run(['build/study/runner','spec/lookup/check.lua','tree',str(home/'lookup'),str(key)],
        check=True,timeout=30,env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1'))
    for name,args in [('check',[]),('space',['lz4']),('space',['lz4',str(key)])]:
        subprocess.run(['build/study/runner',f'spec/footprint/{name}.lua','tree',str(home/(name+str(len(args)))),*args],
            check=True,timeout=30,env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1'))
    for mode in ('pack','prefix','lz4','zstd'):
        key=home/'key'
        key.write_bytes(os.urandom(32))
        key.chmod(0o600)
        for sealed in (False,True):
            args=['build/study/runner','spec/seven/check.lua',str(home/(mode+str(sealed))),mode]
            if sealed: args.append(str(key))
            subprocess.run(args,check=True,timeout=30,env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1'))
