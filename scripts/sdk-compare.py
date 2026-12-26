import csv,subprocess,tempfile
from pathlib import Path
base=Path("build/sdk")
with (base/"sdk-compare.csv").open("w") as a,(base/"sdk-times.csv").open("w") as b:
    summary,ops=csv.writer(a),csv.writer(b)
    summary.writerow("sdk provider rows load_ns reopen_ns written_bytes cold_ns cold_pages ids rss lua_peak sqlite_peak native_pages file_bytes".split())
    ops.writerow("sdk provider rows op trials total_ns p50_ns p95_ns max_ns".split())
    for n in (1000,100000):
        for mode in ("tree","lmdb"):
            for sdk,root in [("0.2",base/"before"),("0.3",".")]:
                with tempfile.TemporaryDirectory(dir=base) as td:
                    path=Path(td)/"db"
                    lines=subprocess.check_output(["build/five/runner","spec/sdk/bench.lua",root,mode,path,str(n)],text=True,timeout=180)
                    data={}
                    for line in lines.splitlines():
                        kind,*vals=line.split(",")
                        if kind=="TIME":ops.writerow([sdk,mode,n,*vals])
                        else:data[kind]=vals
                    if sdk=="0.2": ids=data["INFO"][-1]
                    assert data["INFO"][-1]==ids
                    summary.writerow([sdk,mode,n,*data["INFO"],*data["MEM"],path.stat().st_size])
                    a.flush(); b.flush()
                    print("PASS",sdk,mode,n,flush=True)
