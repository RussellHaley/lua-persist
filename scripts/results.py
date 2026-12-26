"""Render the recorded trial summaries into Typst without mixing environments."""
import csv
from pathlib import Path
from statistics import median

root=Path(__file__).resolve().parents[1]
ops={"contacts":"25 contacts","messages":"25 messages","jobs":"25 jobs + reaction",
     "get":"Message by ID","phone":"Phone index","latest20":"Latest 20",
     "update":"Flag update","enqueue":"Enqueue","react":"React + ack"}
out=['#import "style.typ": note']
for scale in ("base","large"):
    with (root/f"build/bench-{scale}.csv").open() as f:
        rows=list(csv.DictReader(f))
    for platform in (["nuttx","host"] if scale=="base" else ["host"]):
        providers=["tree","sqlite"] if platform=="nuttx" else ["tree","mapped","sqlite"]
        title="NuttX simulator" if platform=="nuttx" else "Mac host"
        out.extend(["#pagebreak()",f"= {title} / {scale} trial",
                    "Latency in microseconds. Each cell shows the median of the three trial p50s followed by the median of the three trial p95s. One job seed batch includes its reaction. Single enqueue and reaction timings are separate.",
                    "#table(columns: (1.3fr,"+"1fr,"*len(providers)+"),",
                    "[*Operation*],"+''.join(f"[*{p.title()}*]," for p in providers)])
        def group(p):
            g=[r for r in rows if r['runtime']==platform and r['provider']==p]
            assert len(g)==3*len(ops)
            return g
        for op,label in ops.items():
            cells=[f"[{label}]"]
            for provider in providers:
                obs=[r for r in group(provider) if r["operation"]==op]
                assert sorted(int(r['trial']) for r in obs)==[1,2,3]
                vals=[median(int(r[k]) for r in obs) for k in ("p50_us","p95_us")]
                cells.append(f"[{vals[0]} / {vals[1]}]")
            out.append(",".join(cells)+",")
        out.extend([")","== Storage and recovery",
                    "#table(columns:(1fr,1fr,1fr,1fr,1fr),",
                    "[*Provider*],[*File MiB*],[*Writes MiB*],[*Sync calls*],[*Open ms*],"])
        for provider in providers:
            obs=group(provider)
            def aggregate(k):
                return median(sum(int(r[k]) for r in obs if int(r['trial'])==trial) for trial in (1,2,3))
            def mid(k):
                return median(int(r[k]) for r in obs)
            out.append(f"[{provider.title()}],[{mid('size')/2**20:.2f}],[{aggregate('bytes')/2**20:.2f}],[{aggregate('syncs')}],[{mid('reopen_us')/1000:.3f}],")
        pages=max(int(r["dirty_pages"]) for r in group("tree"))
        heap=max(int(r["sqlite_heap"]) for r in group("sqlite"))
        out.extend([")",f"Tree peak dirty pages reached {pages} ({4*pages} KiB of page payload), in addition to the 64 KiB cache, 32 KiB allocation map and control structures. SQLite reported {heap:,} bytes of managed heap at peak. Neither measure includes total Lua or process memory.",
                    "#note[File size is the final database length. Write and sync totals cover timed operations only. Reopen includes registration and journal recovery with a warm host filesystem. The tree traverses retained generations. SQLite opens lazily.]"])
(root/"docs/trials.typ").write_text("\n".join(out).replace("Sqlite","SQLite")+"\n")
