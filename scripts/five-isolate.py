import csv, tempfile, subprocess
from pathlib import Path
root=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as temp:
    data=subprocess.check_output(["build/five/runner","spec/five/isolate.lua",temp+"/control"],cwd=root,text=True).splitlines()
    assert len(data)==19 and data[-1]=="PASS"
    with (root/"build/five/control.csv").open("w") as f:
        w=csv.writer(f,lineterminator="\n")
        w.writerow("round layer n total_ns p50_ns p95_ns max_ns".split())
        for i,line in enumerate(data[:-1]):
            w.writerow([1+i//3,*line.split(",")[1:]])
