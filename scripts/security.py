from pathlib import Path
import tempfile, os, subprocess, shutil
import sim_native as sim
sim.binary=sim.root/'build/large-sim/nuttx/nuttx'
with tempfile.TemporaryDirectory() as tmp:
    work=Path(tmp)
    for folder in ('spec','persist'):
        shutil.copytree(sim.root/folder,work/folder)
    key=work/'test.key'
    db=work/'db'
    def new_key():
        key.write_bytes(os.urandom(32))
        key.chmod(0o600)
    def run(phase,code=0,stop='',encrypt=True):
        argv=['build/study/runner','spec/study/secure.lua',mode,str(db),phase]
        if encrypt: argv.append(str(key))
        env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1')
        if stop: env[stop]='1'
        r=subprocess.run(argv,capture_output=True,text=True,env=env,timeout=20)
        assert r.returncode==code and ('PASS' in r.stdout)==(code==0) and (
            not r.stderr or (code==1 and 'PERSIST.' in r.stderr and 'Sanitizer' not in r.stderr)), (argv,r)
    for mode in ['pack','prefix','lz4','zstd']:
        new_key()
        run('seed')
        run('before')
        data=db.read_bytes()
        assert b'sentinel_private_' not in data
        original=key.read_bytes()
        new_key()
        run('before',1)
        key.write_bytes(original)
        key.chmod(0o644)
        run('before',1)
        key.chmod(0o600)
        run('before',1,encrypt=False)
        assert db.read_bytes()==data
        for offset in (0,12,16,32,48,512+32,512+48):
            damaged=bytearray(data)
            damaged[offset]^=1
            db.write_bytes(damaged)
            run('before',1)
            assert db.read_bytes()==damaged
        assert any(data[j:j+4]==b'LPD3' for j in range(1024,len(data),512))
        for offset in (32,48):
            damaged=bytearray(data)
            for pos in range(1024,len(data),512):
                if data[pos:pos+4]==b'LPD3': damaged[pos+offset]^=1
            db.write_bytes(damaged)
            run('before',1)
        db.write_bytes(data[:512])
        run('before',1)
        db.write_bytes(data)
        run('update',81,'LP_STOP_PAGES')
        run('before')
        run('update',82,'LP_STOP_ROOT')
        run('after')
        print('PASS',mode,'faults and recovery',flush=True)
        if mode=='lz4':
            journal_key=work/'journal.key'
            journal_key.write_bytes(os.urandom(32))
            journal_key.chmod(0o600)
            for phase in ('write','version','fail','first','finish','empty'):
                subprocess.run(['build/study/runner','spec/journal.lua','tree',str(work/'journal'),phase,str(journal_key)],
                    timeout=20,check=True,env=dict(os.environ,UBSAN_OPTIONS='halt_on_error=1'))
            sim.run(work,'seven/check.lua /data/scan lz4')
            sim.run(work,'study/records.lua tree /data/rec')
            sim.run(work,'study/secure.lua lz4 /data/db after /data/test.key')
            db.unlink()
            new_key()
            sim.run(work,'study/secure.lua lz4 /data/db seed /data/test.key')
            run('before')
        db.unlink()
