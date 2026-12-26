from pathlib import Path
import os,subprocess,tempfile,shutil
with tempfile.TemporaryDirectory() as tmp:
    folder=Path(tmp)
    runner='build/study/runner'
    key=folder/'key'
    key.write_bytes(os.urandom(32))
    key.chmod(0o600)
    env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1')
    subprocess.run([runner,"spec/reclaim/journal.lua",folder/"journal"],env=env,check=True,timeout=30)
    for kind,args in [('tree',[]),('mapped',[]),('tree',['lz4']),('tree',['lz4',key]),('tree',['pack']),('tree',['prefix']),('tree',['zstd'])]:
        subprocess.run([runner,'spec/reclaim/check.lua',kind,folder/(kind+str(len(args))+str(args[:1])),*args],
                       env=env,check=True,timeout=60)
    for mode,extra in [('classic',[]),('lz4',[]),('lz4',[key])]:
        db=folder/'work'
        def call(action,stop=None):
            settings=env.copy()
            if stop: settings['LP_STOP_'+stop]='1'
            r=subprocess.run([runner,'spec/reclaim/crash.lua',mode,db,action,*extra],env=settings,timeout=30)
            assert r.returncode=={None:0,'PAGES':81,'ROOT':82}[stop],(mode,action,stop,r.returncode)
        call('seed')
        shutil.copyfile(db,folder/'initial')
        call('merge','PAGES')
        call('60')
        call('merge','ROOT')
        call('1')
        if not extra:
            with db.open('r+b') as f: f.write(b'torn')
            call('60')
        shutil.copyfile(folder/'initial',db)
        call('delete')
        call('compact','PAGES')
        call('1')
        call('compact','ROOT')
        call('1')
        call('compact')
        call('1')
        db.unlink()
        print('PASS interrupted merge and compact',mode,bool(extra))
