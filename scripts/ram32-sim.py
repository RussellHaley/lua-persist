import os,shutil,tempfile
from pathlib import Path
import sim_native as sim
sim.binary=sim.root/'build/ram32-sim/nuttx/nuttx'
with tempfile.TemporaryDirectory() as tmp:
    work=Path(tmp)
    for folder in ['spec','persist']:
        shutil.copytree(folder,work/folder)
    key=work/'test.key'
    key.touch(mode=0o600)
    key.write_bytes(os.urandom(32))
    sim.run(work,'ram32/check.lua /data/test /data/test.key')
    sim.run(work,'scale/check.lua /data/cycle cycle /data/test.key')
