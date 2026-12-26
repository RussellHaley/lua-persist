"""Damage only the newest slot of disposable files after tail reclamation."""
from pathlib import Path
import os,subprocess,tempfile
with tempfile.TemporaryDirectory() as tmp:
    subprocess.run(["build/study/runner","spec/footprint/intent.lua",Path(tmp)/"intent"],check=True,timeout=35)
    for engine,mode in [('tree',[]),('mapped',[]),('tree',['lz4'])]:
        db=Path(tmp)/(engine+''.join(mode))
        def run(script):
            subprocess.run(['build/study/runner','spec/footprint/'+script+'.lua',engine,db,*mode],
                check=True,timeout=35,env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1'))
        run('space')
        # Ten commits. Generation ten occupies slot zero.
        with db.open('r+b') as f: f.write(b'torn')
        run('previous')
