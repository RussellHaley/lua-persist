from sim_native import run,root
from pathlib import Path
import tempfile,shutil
with tempfile.TemporaryDirectory() as td:
    work=Path(td)
    shutil.copytree(root/'build/footprint/release/packed/persist',work/'persist')
    shutil.copytree(root/'spec',work/'spec')
    run(work,"footprint/check.lua tree /data/compiled")
    run(work,"footprint/space.lua tree /data/sizing")
    run(work,"run.lua tree /data/standard")
