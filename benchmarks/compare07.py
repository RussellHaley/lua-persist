"""Rotate matched SDK builds against prepared SQLite+C. Run make host in each checkout first."""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import random
import shlex
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[1]
HERE = ROOT / "benchmarks"
IO = "bytes syncs reads frames frame_bytes meta_bytes spills spill_bytes rewrites native_peak peak_pages db_bytes journal_bytes buffered_spills buffered_reads elided_spills".split()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--traffic",action="store_true",help="Separate write study with SQLite VFS accounting and atomic delete")
    ap.add_argument("--arm", action="append", default=[], metavar="LABEL=CHECKOUT")
    ap.add_argument("--rounds", type=int, default=5)
    ap.add_argument("--engines", default="mbedtls,openssl,native")
    ap.add_argument("--cases", default="none,scalar,compound", help="Also accepts base or large for the v3 CRUD fixture")
    ap.add_argument("--output", type=Path, required=True)
    args = ap.parse_args()
    env = os.environ.copy()
    env.pop("LP_MEASURE_WRITES",None)
    if args.traffic: env["LP_MEASURE_WRITES"]="1"
    arms = {k: Path(v).resolve() for k, v in (a.split("=", 1) for a in args.arm)} or {"working": ROOT}
    if args.rounds < 1 or "control" in arms:
        ap.error("Use at least one round and distinct labels other than control")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    rng = random.Random(732)
    fixture = out / "bodies"
    fixture.write_bytes(b"".join((rng.randbytes(96).hex()[:96] if i % 4 == 0 else
        ("Meet at station %d, bring the keys. " % i).ljust(96, " ")).encode() for i in range(64)))
    binary = out / "sqlite-c"
    flags = shlex.split(sp.check_output(["pkg-config", "--cflags", "--libs", "sqlite3"], text=True))
    sp.run([os.environ.get("CC", "cc"), "-O2", "-Wall", "-Wextra", "-Werror", "-I",
            HERE / "workloads", HERE / "indexed07.c", *flags, "-o", binary], check=True)
    meta = {"traffic": args.traffic, "rounds": args.rounds, "cases": args.cases,
            "engines": args.engines, "sqlite_flags": flags,
            "compiler": sp.check_output([os.environ.get("CC","cc"),"--version"],text=True).splitlines()[0], "sqlite": sp.check_output(["pkg-config","--modversion","sqlite3"],text=True).strip(),
            "runner": {p.name: digest(p) for p in (HERE / "indexed07.c", HERE / "indexed07.lua", HERE / "sqlite-traffic07.h",
            HERE / "workloads/bulk.lua", fixture, Path(__file__))}, "arms": {}}
    for label, root in arms.items():
        paths = list((root / "persist").rglob("*.lua")) + [root / "build/host" / p for p in
            ("runner", "lp_native.so", "pool/lp_native.so", "pool-mbedtls/lp_native.so", "raw")]
        meta["arms"][label] = {str(p.relative_to(root)): digest(p) for p in sorted(paths)}
    (out / "environment.json").write_text(json.dumps(meta, indent=2) + "\n")
    with (out / "trials.csv").open("w") as f:
        table = csv.writer(f)
        table.writerow("round order arm engine case phase n total_ns p50_ns p95_ns p99_ns max_ns rss lua_peak sqlite_peak disk".split() + IO)
        for trial in range(args.rounds):
            for case in args.cases.split(","):
                crud = case in ("base","large")
                assert crud or case in ("none","scalar","compound")
                players = [("control","c")] + [(k,e) for e in args.engines.split(",") for k in arms]
                shift = trial % len(players)
                players = players[shift:] + players[:shift]
                if trial % 2:
                    players.reverse()
                for pos,(label,engine) in enumerate(players,1):
                    root = arms.get(label, next(iter(arms.values())))
                    with tempfile.TemporaryDirectory(dir=out) as work:
                        db, key = Path(work)/"db", Path(work)/"key"
                        with os.fdopen(os.open(key, os.O_CREAT|os.O_EXCL|os.O_WRONLY, 0o600), "wb") as file:
                            file.write(os.urandom(32))
                        if engine=="c":
                            cmd = ["build/host/raw",db,case,fixture] if crud else [binary,db,case,"10000"]
                        elif crud:
                            code = {"native":"compact","openssl":"aes"}.get(engine,engine)
                            cmd = ["build/host/runner",HERE/"workloads/bulk.lua",code,db,case,key,fixture]
                        else:
                            assert engine in ("native","openssl","mbedtls")
                            cmd = ["build/host/runner",HERE/"indexed07.lua",engine,db,key,case,"10000"]
                        print(trial+1,pos,label,engine,case,flush=True)
                        log = sp.check_output(cmd,cwd=root,env=env,text=True,timeout=1200).splitlines()
                        assert log.pop()=="PASS"
                        traffic, times, memory = {}, {}, None
                        for line in log:
                            tag,*row = line.replace("\t",",").split(",")
                            if tag=="MEM":
                                memory = row[:3]
                            elif tag=="TRAFFIC":
                                assert len(row)==len(IO)+1
                                traffic[row[0]]=row[1:]
                            elif tag=="TIME":
                                assert len(row)==7
                                times[row[0]]=row[1:]
                            else:
                                assert tag=="TREE"
                        assert memory and len(times)==(30 if crud else (3 if case=="none" else 4)+args.traffic)
                        for phase,sample in times.items():
                            table.writerow([trial+1,pos,label,engine,case,phase,*sample,*memory,
                                db.stat().st_size,*traffic.get(phase,[""]*len(IO))])
                        f.flush()


if __name__=="__main__":
    main()
