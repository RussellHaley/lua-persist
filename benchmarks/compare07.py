"""Rotate matched SDK builds against prepared SQLite+C. Run make host in each checkout first."""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import random
import re
import shlex
import shutil
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[1]
HERE = ROOT / "benchmarks"
IO = "bytes syncs reads frames frame_bytes meta_bytes spills spill_bytes rewrites native_peak peak_pages db_bytes journal_bytes buffered_spills buffered_reads elided_spills".split()
INDEXED_CASES = {"none", "scalar", "compound"}
CRUD_CASES = {"base", "large"}
DISTRIBUTIONS = ("cyclic", "grouped", "random", "skewed")
FILTERED_PHASES = {"update_id_match", "update_id_reject", "update_id_miss", "update_id_range", "update_single"}
CAPACITY = re.compile(r"\bPERSIST\.(CAPACITY|DIRTY_LIMIT|SPACE_LIMIT)\b")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--traffic",action="store_true",help="Separate write study with SQLite VFS accounting and atomic delete")
    ap.add_argument("--arm", action="append", default=[], metavar="LABEL=CHECKOUT")
    ap.add_argument("--rotation",type=int,default=0,help="Starting rotation for independent server rounds")
    ap.add_argument("--rounds", type=int, default=5)
    ap.add_argument("--engines", default="mbedtls,openssl,native")
    ap.add_argument("--cases", default="none,scalar,compound", help="Also accepts base or large for the v3 CRUD fixture")
    ap.add_argument("--rows", type=int, default=10000, help="Indexed fixture rows, from 1280 to 10000000")
    ap.add_argument("--filtered", action="store_true", help="Add exact-ID, narrow ID range and single-row updates")
    ap.add_argument("--profile", choices=("ram32", "pc"), default="ram32",
                    help="Use pc with the indexed OpenSSL arm for 256 cache and 64 dirty pages")
    ap.add_argument("--groups", type=int, default=64, help="Number of groups, from 2 to 4096")
    ap.add_argument("--distribution", choices=DISTRIBUTIONS, default="cyclic",
                    help="Group assignment for indexed fixtures")
    ap.add_argument("--extra-index", action="store_true", help="Add a scalar stamp index in the compound case")
    ap.add_argument("--cache-pages", type=int, help="PC SDK cache pages (default 256)")
    ap.add_argument("--dirty-pages", type=int, help="PC SDK dirty pages (default 64)")
    ap.add_argument("--output", type=Path, required=True)
    args = ap.parse_args()
    cases, engines = args.cases.split(","), args.engines.split(",")
    if any(case not in INDEXED_CASES | CRUD_CASES for case in cases) or len(set(cases)) != len(cases):
        ap.error("Use distinct cases from none,scalar,compound,base,large")
    if not 1280 <= args.rows <= 10000000:
        ap.error("--rows must be between 1280 and 10000000")
    if not INDEXED_CASES.intersection(cases) and (args.filtered or args.rows != 10000):
        ap.error("--rows and --filtered apply to indexed cases")
    if INDEXED_CASES.intersection(cases) and (set(engines) - {"native", "openssl", "mbedtls"}):
        ap.error("Use native,openssl,mbedtls engines for indexed cases")
    if len(set(engines)) != len(engines) or "" in engines:
        ap.error("Use distinct nonempty engine names")
    if args.profile == "pc" and (engines != ["openssl"] or not INDEXED_CASES.issuperset(cases)):
        ap.error("--profile pc requires --engines openssl and indexed cases")
    if not 2 <= args.groups <= 4096:
        ap.error("--groups must be between 2 and 4096")
    if INDEXED_CASES.isdisjoint(cases) and (args.groups != 64 or args.distribution != "cyclic"):
        ap.error("--groups and --distribution apply to indexed fixtures")
    if args.extra_index and "compound" not in cases:
        ap.error("--extra-index requires the compound case")
    if args.profile != "pc" and (args.cache_pages is not None or args.dirty_pages is not None):
        ap.error("--cache-pages and --dirty-pages require --profile pc")
    cache_pages = args.cache_pages if args.cache_pages is not None else (256 if args.profile == "pc" else 32)
    dirty_pages = args.dirty_pages if args.dirty_pages is not None else (64 if args.profile == "pc" else 32)
    if not 16 <= cache_pages <= 2048 or cache_pages % 16:
        ap.error("--cache-pages must be a multiple of 16 between 16 and 2048")
    if not 16 <= dirty_pages <= 128:
        ap.error("--dirty-pages must be between 16 and 128")
    arms = {}
    for arm in args.arm:
        label, sep, path = arm.partition("=")
        if not sep or not path or not label or label == "control" or label in arms:
            ap.error("Use distinct nonempty LABEL=CHECKOUT arms, with labels other than control")
        arms[label] = Path(path).resolve()
    if args.rounds < 1:
        ap.error("Use at least one round")
    # The three indexed sources can be staged separately when comparing SDK builds.
    checkout = next((p for p in (ROOT, Path.cwd(), *arms.values())
                     if (p / "benchmarks/sqlite-traffic07.h").is_file()
                     and (p / "benchmarks/workloads/meter.h").is_file()), None)
    if checkout is None:
        ap.error("Run this benchmark from the SDK checkout when the sources are staged separately")
    support = checkout / "benchmarks"
    arms = arms or {"working": checkout}
    env = os.environ.copy()
    env.pop("LP_MEASURE_WRITES",None)
    if args.traffic: env["LP_MEASURE_WRITES"]="1"
    out = args.output.resolve()
    if args.rows >= 1000000:
        disk = next(p for p in (out, *out.parents) if p.is_dir())
        required = 512 * (1024**2 + args.rows)
        free = shutil.disk_usage(disk).free
        if free < required:
            ap.error(f"The indexed fixture needs {required:,} bytes free for a trial, {free:,} available")
    out.mkdir(parents=True, exist_ok=False)
    rng = random.Random(732)
    fixture = out / "bodies"
    fixture.write_bytes(b"".join((rng.randbytes(96).hex()[:96] if i % 4 == 0 else
        ("Meet at station %d, bring the keys. " % i).ljust(96, " ")).encode() for i in range(64)))
    binary = out / "sqlite-c"
    flags = shlex.split(sp.check_output(["pkg-config", "--cflags", "--libs", "sqlite3"], text=True))
    sp.run([os.environ.get("CC", "cc"), "-O2", "-Wall", "-Wextra", "-Werror", "-I", support,
            "-I", support / "workloads", HERE / "indexed07.c", *flags, "-o", binary], check=True)
    meta = {"traffic": args.traffic, "rounds": args.rounds, "cases": args.cases,
            "engines": args.engines, "rows": args.rows, "filtered": args.filtered, "profile": args.profile,
            "groups": args.groups, "distribution": args.distribution, "extra_index": args.extra_index,
            "sdk_cache_pages": cache_pages,
            "sdk_encrypted_dirty_pages": dirty_pages if set(engines) & {"openssl", "mbedtls"} else None,
            "sqlite_flags": flags,
            "compiler": sp.check_output([os.environ.get("CC","cc"),"--version"],text=True).splitlines()[0], "sqlite": sp.check_output(["pkg-config","--modversion","sqlite3"],text=True).strip(),
            "runner": {p.name: digest(p) for p in (HERE / "indexed07.c", HERE / "indexed07.lua", support / "sqlite-traffic07.h",
            support / "workloads/meter.h", support / "workloads/bulk.lua", fixture, Path(__file__))}, "arms": {}}
    for label, root in arms.items():
        paths = list((root / "persist").rglob("*.lua")) + [root / "build/host" / p for p in
            ("runner", "lp_native.so", "pool/lp_native.so", "pool-mbedtls/lp_native.so", "raw")]
        meta["arms"][label] = {str(p.relative_to(root)): digest(p) for p in sorted(paths)}
    (out / "environment.json").write_text(json.dumps(meta, indent=2) + "\n")
    capacity_path = out / "capacity.csv"
    mode = "--filtered" if args.filtered else "--regular"
    indexed_args = [str(args.rows), mode, str(args.groups), args.distribution]
    with (out / "trials.csv").open("w") as f:
        table = csv.writer(f)
        table.writerow("round order arm engine case phase n total_ns p50_ns p95_ns p99_ns max_ns rss lua_peak sqlite_peak disk".split() + IO)
        for trial in range(args.rounds):
            for case in cases:
                crud = case in CRUD_CASES
                expected = {"insert", "update_value", "update_key"}
                if case != "none" and not crud:
                    expected.add("point" if case == "scalar" else "latest20")
                if args.traffic:
                    expected.add("delete")
                if args.filtered:
                    expected.update(FILTERED_PHASES)
                players = [("control","c")] + [(k,e) for e in engines for k in arms]
                shift = (trial + args.rotation) % len(players)
                players = players[shift:] + players[:shift]
                if (trial + args.rotation) % 2:
                    players.reverse()
                for pos,(label,engine) in enumerate(players,1):
                    root = arms.get(label, next(iter(arms.values())))
                    extra = "--extra-index" if args.extra_index and case == "compound" else "--single-index"
                    with tempfile.TemporaryDirectory(dir=out) as work:
                        db, key = Path(work)/"db", Path(work)/"key"
                        with os.fdopen(os.open(key, os.O_CREAT|os.O_EXCL|os.O_WRONLY, 0o600), "wb") as file:
                            file.write(os.urandom(32))
                        if engine=="c":
                            cmd = ["build/host/raw",db,case,fixture] if crud else [binary,db,case,*indexed_args,extra]
                        elif crud:
                            code = {"native":"compact","openssl":"aes"}.get(engine,engine)
                            cmd = ["build/host/runner",support/"workloads/bulk.lua",code,db,case,key,fixture]
                        else:
                            cmd = ["build/host/runner",HERE/"indexed07.lua",engine,db,key,case,
                                   *indexed_args,extra,args.profile,str(cache_pages),str(dirty_pages)]
                        print(trial+1,pos,label,engine,case,flush=True)
                        timeout = 1200 if crud else max(1200, args.rows // 1000)
                        result = sp.run(cmd,cwd=root,env=env,text=True,capture_output=True,timeout=timeout)
                        if result.returncode:
                            limit = CAPACITY.search(result.stderr) if not crud and engine != "c" else None
                            if not limit:
                                raise RuntimeError(f"{label} {engine} {case} exited {result.returncode}\n"
                                                   f"{result.stderr[-4000:]}\n{result.stdout[-2000:]}")
                            new_file = not capacity_path.exists()
                            with capacity_path.open("a", newline="") as status:
                                status_table = csv.writer(status)
                                if new_file:
                                    status_table.writerow("round order arm engine case rows code".split())
                                status_table.writerow([trial+1,pos,label,engine,case,args.rows,limit[0]])
                            print(f"  {limit[0]} at {args.rows} rows",flush=True)
                            continue
                        log = result.stdout.splitlines()
                        assert log and log.pop()=="PASS"
                        traffic, times, memory = {}, {}, None
                        for line in log:
                            tag,*row = line.replace("\t",",").split(",")
                            if tag=="MEM":
                                memory = row[:3]
                            elif tag=="TRAFFIC":
                                assert len(row)==len(IO)+1
                                traffic[row[0]]=row[1:]
                            elif tag=="TIME":
                                assert len(row)==7 and row[0] not in times
                                times[row[0]]=row[1:]
                            else:
                                assert tag=="TREE"
                        assert memory and (len(times)==30 if crud else times.keys()==expected)
                        for phase,sample in times.items():
                            table.writerow([trial+1,pos,label,engine,case,phase,*sample,*memory,
                                db.stat().st_size,*traffic.get(phase,[""]*len(IO))])
                        f.flush()
    return 75 if capacity_path.exists() else 0


if __name__=="__main__":
    raise SystemExit(main())
