import csv
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from sim_native import run,root

large="--large" in sys.argv
size="large" if large else "base"
cases=[("host","tree"),("host","mapped"),("host","sqlite")]
if not large:
    cases += [("nuttx","tree"),("nuttx","sqlite")]
with tempfile.TemporaryDirectory() as tmp, (root/f"build/bench-{size}.csv").open("w") as f:
    w=csv.writer(f)
    w.writerow("runtime provider trial operation n total_us p50_us p95_us max_us bytes syncs dirty_pages sqlite_heap reopen_us size".split())
    folder=Path(tmp)
    for sub in ("spec","persist"):
        shutil.copytree(root/sub,folder/sub)
    for trial in range(1,4):
        for runtime,engine in (cases if trial%2 else reversed(cases)):
            print(size,runtime,engine,trial,flush=True)
            p=folder/f"{runtime}{engine}{trial}"
            if runtime=="nuttx":
                log=run(folder,f"bench.lua {engine} /data/{p.name}")
            else:
                log=subprocess.check_output(["lua","spec/bench.lua",engine,str(p),size],cwd=root,text=True)
            assert f"PASS benchmark {engine}" in log
            lines=log.splitlines()
            reopen=next(x.split(",")[1] for x in lines if x.startswith("OPEN,"))
            data=[x.split(",")[1:] for x in lines if x.startswith("DATA,")]
            assert len(data)==9
            for row in data:
                w.writerow([runtime,engine,trial,*row,reopen,p.stat().st_size])
            f.flush()
            p.unlink()
