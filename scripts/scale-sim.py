"""Exercise the large-volume lifecycle on the isolated NuttX study simulator after LP_LARGE_STUDY=1 staging."""
import tempfile,os,shutil,sys
from pathlib import Path
import sim_native as sim
sim.binary=sim.root/'build/large-sim/nuttx/nuttx'
with tempfile.TemporaryDirectory() as tmp:
    work=Path(tmp)
    for folder in ('spec','persist'):
        shutil.copytree(sim.root/folder,work/folder)
    key=work/'test.key'
    key.touch(mode=0o600)
    key.write_bytes(os.urandom(32))
    sim.run(work,'scale/check.lua /data/db cycle /data/test.key')
    if '--dense' in sys.argv:
        import scale
        if shutil.disk_usage(tmp).free<6*1024**3: raise RuntimeError('insufficient free space')
        scale.build('new')
        db=work/'cross'
        n='1500120'
        log=scale.run('new','spec/scale/dense.lua',db,'build',n,'0',timeout=300)
        assert log.endswith('PASS') and db.stat().st_size>2**31
        print('Dense database',db.stat().st_size,'bytes',flush=True)
        # Disposable simulator-only fixture key, shared with the host issuer.
        key.write_bytes(scale.host.secrets[:32])
        sim.run(work,'scale/cross.lua /data/cross sim '+n+' /data/test.key')
        sim.run(work,'scale/cross.lua /data/cross reopen '+n+' /data/test.key')
        print(scale.run('new','spec/scale/cross.lua',db,'host',n),flush=True)
