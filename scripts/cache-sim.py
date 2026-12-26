"""Exercise the cache on the isolated NuttX study simulator after LP_STUDY=1 staging."""
import tempfile,os,shutil
from pathlib import Path
import sim_native as sim
sim.binary=sim.root/'build/study-sim/nuttx/nuttx'
with tempfile.TemporaryDirectory() as tmp:
    work=Path(tmp)
    for folder in ('spec','persist'):
        shutil.copytree(sim.root/folder,work/folder)
    key=work/'test.key'
    key.touch(mode=0o600)
    key.write_bytes(os.urandom(32))
    sim.run(work,'cache-check.lua /data/db /data/test.key')
