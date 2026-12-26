"""Build and verify all rows, then exercise updates across region boundaries."""
import scale,tempfile
from pathlib import Path
scale.out=Path('build/unify').resolve()
for stage in ['base','final']:
    print(stage,flush=True)
    with tempfile.TemporaryDirectory(dir=scale.out) as temp:
        for op in ['build','verify','read','overwrite']:
            print(scale.run(stage,'spec/scale/dense.lua',Path(temp)/'db',op,'1500120','0',timeout=240),flush=True)
