"""Sequential, restartable build-server benchmarks. See docs/build-server.typ."""
import argparse
import csv
from contextlib import nullcontext
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import shutil
import statistics
import subprocess as sp
import sys
import tempfile
import time
from collections import defaultdict

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
SUITES = {"smoke": [2000], "update100k": [100000], "extended": [10000, 100000, 1000000, 10000000]}
FAMILIES = ("bulk", "indexed", "traffic", "rebuild", "recovery", "footprint")
TOOLS = ("server07.py", "alloc07.c", "job-recovery07.lua", "transactions.py", "transactions.lua", "transactions.c",
         "compare07.py", "indexed07.c", "indexed07.lua", "sqlite-traffic07.h", "workloads/meter.h",
         "index-rebuild.py", "index-rebuild.lua", "footprint04.py")
MODULES = ("runner", "lp_native.so", "pool/lp_native.so", "pool-mbedtls/lp_native.so", "lp_lmdb.so")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def save(path, obj):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(obj, indent=2, sort_keys=True) + "\n")
    tmp.replace(path)


def git(root, *args):
    return sp.check_output(["git", *args], cwd=root, text=True).strip()


def baseline(ref):
    """Build a detached local clone without borrowing files from the current implementation."""
    sha = git(ROOT, "rev-parse", "--verify", "--end-of-options", ref+"^{commit}")
    dest = ROOT / "build/server-revs" / sha
    if not dest.exists():
        dest.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
            tree = Path(tmp) / "checkout"
            sp.run(["git", "clone", "-q", "--local", "--no-checkout", ROOT, tree], check=True)
            sp.run(["git", "checkout", "-q", "--detach", sha], cwd=tree, check=True)
            for path in ("build/lmdb", "build/study/deps/lz4", "build/study/deps/mbedtls"):
                if (ROOT / path / ".git").exists():
                    sp.run(["git", "clone", "-q", "--local", ROOT / path, tree / path], check=True)
            sp.run(["make", "host"], cwd=tree, check=True)
            tree.rename(dest)
    if git(dest, "rev-parse", "HEAD") != sha or git(dest, "status", "--porcelain"):
        raise SystemExit(f"Unexpected changes in cached baseline {dest}")
    return dest


def provenance(root):
    paths = list((root/"persist").rglob("*.lua"))
    paths += [root/"build/host"/name for name in MODULES]
    paths += [p for p in (root/"native").iterdir() if p.suffix in (".inc", ".h", ".c")]
    return {"revision": git(root, "rev-parse", "HEAD"),
            "dirty": bool(git(root, "status", "--porcelain")),
            "hashes": {str(p.relative_to(root)): digest(p) for p in sorted(paths)}}


def recover(sdk, folder, profile, engine, size):
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        key = Path(tmp)/"key"
        with os.fdopen(os.open(key, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as f:
            f.write(os.urandom(32))
        module = "pool-mbedtls" if engine=="mbedtls" else "pool" if profile=="ram32" else ""
        env = dict(os.environ, LUA_CPATH=str(sdk/"build/host"/module/"?.so"),
                   LUA_PATH="./?.lua;./?/init.lua")
        cmd = [sdk/"build/host/runner", HERE/"job-recovery07.lua", Path(tmp)/"store", key, str(size), profile]
        for action, expected in (("interrupt", 73), ("resume", 0)):
            r = sp.run(cmd+[action], cwd=sdk, env=env, capture_output=True, text=True)
            if r.returncode != expected:
                raise RuntimeError(f"Unexpected {action} exit {r.returncode}: {r.stderr[-800:]}")
        row = next(line.split(",")[1:] for line in r.stdout.splitlines() if line.startswith("RECOVERY,"))
        if int(row[3]) != size or not 0 < int(row[2]) < size:
            raise RuntimeError("Recovery count mismatch")
        with (folder/"recovery.csv").open("x") as f:
            w = csv.writer(f)
            w.writerow(["open_ns","resume_ns","checkpoint_rows","verified_rows"])
            w.writerow(row)


def read_csv(path):
    with path.open(newline="") as f:
        return list(csv.DictReader(f))


def execute(args, task, sdks, folder, fixtures):
    family, arm, size, trial, engine = task
    sdk = sdks[arm]
    profile = args.profile
    py = [sys.executable, "-B"]
    common = ["--profile", profile]
    def command(cmd):
        with (folder/"log.txt").open("a") as f:
            result = sp.run(cmd, stdout=f, stderr=sp.STDOUT, cwd=ROOT, env=dict(os.environ,TMPDIR=str(folder)))
        if result.returncode not in (0, 75):
            raise RuntimeError(f"See {folder}/log.txt\n"+(folder/"log.txt").read_text()[-800:])
        return result.returncode

    if family == "bulk":
        providers = ["mbedtls", "openssl", "c"] if profile=="ram32" else ["openssl", "c"]
        if args.suite!="update100k" and profile=="ram32":
            providers += ["native", "sqlite", "lmdb"]
        pos = (trial-1) % len(providers)
        providers = providers[pos:]+providers[:pos]
        cmd = py+[HERE/"transactions.py", "--sdk-root", sdk, "--output", folder/"tx",
                  "--sizes", str(size), "--providers", ",".join(providers), "--reserve-gib", str(args.reserve_gib),
                  "--include-auto", "--chunk", str(args.chunk)]+common
        if args.metrics:
            cmd.append("--extended-metrics")
        if args.suite=="update100k":
            cmd += ["--operations", "update", "--modes", "atomic,automatic"]
        if fixtures is not None:
            cmd += ["--seed-fixtures", fixtures]
        if (folder/"tx/environment.json").is_file():
            cmd.append("--resume")
        if command(cmd):
            raise RuntimeError("Unexpected bulk driver exit")
        result = folder/"tx/cases.csv"
        rows = read_csv(result)
        if not rows or any(r["status"]=="ok" and (int(r["verified_rows"])!=size or
                (r["operation"]=="update" and int(r["changed_rows"])!=size)) for r in rows):
            raise RuntimeError("Unverified bulk result")
        if args.suite=="update100k":
            expected = {(p,m) for p in providers for m in ("atomic","automatic") if p!="c" or m=="atomic"}
            if {(r["provider"],r["mode"]) for r in rows} != expected or len(rows)!=len(expected):
                raise RuntimeError("Incomplete 100K matrix")
        return [result, folder/"tx/environment.json", folder/"tx/complete.json", folder/"tx/cases.json"], any(r["status"]!="ok" for r in rows)
    if family in ("indexed","traffic"):
        cmd = py+[HERE/"compare07.py", "--filtered", "--rows", str(size), "--output", folder/"index",
                  "--rounds", "1", "--cases", engine, "--arm", arm+"="+str(sdk),
                  "--engines", "mbedtls,openssl,native" if profile=="ram32" else "openssl"]+common
        cmd.extend(["--rotation",str(trial-1)])
        if family=="traffic":
            cmd.append("--traffic")
        status=command(cmd)
        files=[folder/"index/trials.csv",folder/"index/environment.json"]
        if status:
            files.append(folder/"index/capacity.csv")
        return files, bool(status)
    if family=="rebuild":
        result=folder/"rebuild.csv"
        cmd=py+[HERE/"index-rebuild.py","--sdk-root",sdk,"--crypto",engine,
                "--rows",str(size),"--repetitions","1","--output",result]+common
        if size<=1000000:
            cmd+=["--interrupt-after","2"]
        if command(cmd):
            return [folder/"log.txt"], True
        rows=read_csv(result)
        if len(rows)!=2 or any(int(r["verified_rows"])!=size or
                (size<=1000000 and not int(r["interruptions"])) for r in rows):
            raise RuntimeError("Rebuild verification failed")
        return [result],False
    if family=="recovery":
        recover(sdk, folder, profile, engine, size)
        return [folder/"recovery.csv"],False
    if family=="footprint":
        result=folder/"footprint.csv"
        with result.open("x") as f:
            sp.run(py+[HERE/"footprint04.py", "--baseline", git(sdk,"rev-parse","HEAD"),
                      "--baseline-host", sdk/"build/host"], stdout=f, check=True, cwd=ROOT)
        return [result],False
    raise ValueError(family)


def summarize(out, done):
    groups=defaultdict(list)
    for item in done.values():
        family,arm,n,trial,case=item["task"]
        for rel in item["files"]:
            path=out/rel
            if path.suffix!=".csv" or path.name in ("capacity.csv","footprint.csv"):
                continue
            for r in read_csv(path):
                phases=("", "", "", "")
                if family=="bulk":
                    if r["status"]!="ok":
                        continue
                    engine,op,ns=r["provider"],r["operation"]+"-"+r["mode"],r["elapsed_ns"]
                    issued,syncs=r["native_written_bytes"],r["native_syncs"]
                    phases=tuple(r[k] for k in ("seed_ns","copy_ns","verification_ns","fixture_verification_ns"))
                    if engine in ("c","lmdb","sqlite"):
                        issued=syncs=""
                elif family in ("indexed","traffic"):
                    engine,op,ns=r["engine"],r["phase"],r["p50_ns"]
                    issued,syncs=r["bytes"],r["syncs"]
                elif family=="rebuild":
                    engine,op,ns=case,r["mode"],r["downtime_ns"]
                    issued,syncs=r["engine_bytes"],r["engine_syncs"]
                else:
                    engine,op,ns=case,"resume",r["resume_ns"]
                    issued=syncs=""
                groups[family,n,case,op,engine,arm].append((int(ns),issued,syncs,*phases))
    tmp=out/"summary.tmp"
    with tmp.open("w",newline="") as f:
        w=csv.writer(f)
        w.writerow("family rows case operation engine arm samples median_ns p95_ns p99_ns bytes syncs baseline_ns delta_percent sqlite_c_ns seed_total_ns copy_median_ns verification_median_ns fixture_verification_total_ns".split())
        def med(rows,i=0):
            vals=[int(r[i]) for r in rows if r[i]!=""]
            return statistics.median(vals) if vals else ""
        def total(rows,i):
            vals=[int(r[i]) for r in rows if r[i]!=""]
            return sum(vals) if vals else ""
        for key,values in sorted(groups.items()):
            family,n,case,op,engine,arm=key
            times=sorted(r[0] for r in values)
            mid=med(values)
            base=groups.get((*key[:-1],"baseline"),[])
            ref=med(base) if arm=="candidate" and len(base)==len(values) else ""
            sql=med(groups.get((family,n,case,op,"c",arm),[]))
            w.writerow([*key,len(values),mid,times[math.ceil(.95*len(times))-1] if len(times)>=20 else "",
                        times[math.ceil(.99*len(times))-1] if len(times)>=100 else "",med(values,1),med(values,2),
                        ref,round((mid/ref-1)*100,3) if ref else "",sql,
                        total(values,3),med(values,4),med(values,5),total(values,6)])
    tmp.replace(out/"summary.csv")


def schedule(args, sdks):
    crypto=["mbedtls","openssl"] if args.profile=="ram32" else ["openssl"]
    arms=list(sdks)
    if "footprint" in args.families:
        yield ("footprint",arms[0],0,1,"host")
    for size in args.sizes:
        for trial in range(1,args.rounds+1):
            for family in args.families:
                if family=="footprint" or (family=="recovery" and size>1000000):
                    continue
                if family in ("indexed","traffic"):
                    cases=["none","scalar","compound"]
                elif family in ("recovery","rebuild"):
                    cases=crypto
                else:
                    cases=["records"]
                for case in cases:
                    for arm in arms if trial%2 else reversed(arms):
                        yield family,arm,size,trial,case


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--suite", choices=SUITES, default="smoke")
    ap.add_argument("--profile",choices=("ram32","pc"),default="ram32")
    ap.add_argument("--sizes",help="Override smoke/extended sizes, 2000 to 10000000")
    ap.add_argument("--families",help="Comma-separated subset of "+",".join(FAMILIES))
    ap.add_argument("--rounds",type=int)
    ap.add_argument("--chunk",type=int,default=25)
    ap.add_argument("--baseline",help="Local tag or commit to build with the same benchmark scripts")
    ap.add_argument("--reserve-gib",type=float,default=1.0)
    ap.add_argument("--output",type=Path,required=True)
    ap.add_argument("--metrics",action="store_true",help="Collect extra transaction diagnostics in a separate run")
    ap.add_argument("--resume",action="store_true")
    fixture_mode=ap.add_mutually_exclusive_group()
    fixture_mode.add_argument("--seed-fixtures",action="store_true",help="Build and reuse temporary seeds in update100k")
    fixture_mode.add_argument("--fixture-dir",help="Run update100k against already prepared fixtures")
    ap.add_argument("--plan",action="store_true",help="Print the schedule without building or writing")
    args=ap.parse_args()
    if (args.seed_fixtures or args.fixture_dir) and (args.suite!="update100k" or args.baseline):
        ap.error("fixture mode requires update100k without a baseline checkout")
    if args.fixture_dir:
        args.fixture_dir=str(Path(args.fixture_dir).resolve())
    if args.suite=="update100k" and (args.sizes or args.families):
        ap.error("update100k fixes both size and operation")
    try:
        args.sizes=[int(n) for n in args.sizes.split(",")] if args.sizes else SUITES[args.suite]
    except ValueError:
        ap.error("sizes must be comma-separated integers")
    args.families=args.families.split(",") if args.families else (["bulk"] if args.suite=="update100k" else list(FAMILIES))
    if args.rounds is None:
        args.rounds={"smoke":1,"update100k":5,"extended":1}[args.suite]
    if (len(set(args.sizes))!=len(args.sizes) or not all(2000<=n<=10000000 for n in args.sizes)
            or not set(args.families)<=set(FAMILIES) or len(set(args.families))!=len(args.families)
            or not 1<=args.rounds<=1000 or not 1<=args.chunk<=100000000
            or not math.isfinite(args.reserve_gib) or args.reserve_gib<0):
        ap.error("invalid sizes, families, rounds, chunk or disk reserve")
    sdks={"baseline":None} if args.baseline else {}
    sdks["candidate"]=ROOT
    tasks=list(schedule(args,sdks))
    if not tasks:
        ap.error("no supported tasks for this size and family")
    if args.plan:
        for task in tasks:
            print(*task)
        return
    if not __debug__:
        ap.error("Python assertions must be enabled")
    out=args.output.resolve()
    out.mkdir(parents=True,exist_ok=True)
    lock=(out/".lock").open("a")
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    manifest=out/"environment.json"
    if manifest.exists() and not args.resume:
        ap.error("output exists; supply --resume or a new location")
    if not manifest.exists() and any(p.name!=".lock" for p in out.iterdir()):
        ap.error("new output must be empty")
    if args.baseline:
        sdks["baseline"]=baseline(args.baseline)
    for name in list(os.environ):
        if name.startswith(("LUA_PATH","LUA_CPATH","LUA_INIT")) or name in ("LP_MEASURE_WRITES","PYTHONOPTIMIZE"):
            del os.environ[name]
    config={k:v for k,v in vars(args).items() if k not in ("output","resume","plan") and (k not in ("seed_fixtures","fixture_dir") or v)}
    machine={"host":platform.node(),"platform":platform.platform(),"cpu":platform.processor() or platform.machine(),
             "python":platform.python_version(),"compiler":sp.check_output([os.environ.get("CC","cc"),"--version"],text=True).splitlines()[0],
             "libraries":{lib:sp.check_output(["pkg-config","--modversion",lib],text=True).strip()
                          for lib in ("lua","sqlite3","openssl","libzstd")}}
    identity={"machine":machine,"config":config,"sdks":{a:provenance(r) for a,r in sdks.items()},
              "drivers":{n:digest(HERE/n) for n in TOOLS}}
    if manifest.exists():
        if json.loads(manifest.read_text())!=identity:
            ap.error("machine, inputs, revision or settings changed; choose a new output location")
    else:
        save(manifest,identity)
    ledger=out/"progress.json"
    done=json.loads(ledger.read_text()) if ledger.exists() else {}
    expected={"-".join(map(str,t)):t for t in tasks}
    if not set(done)<=set(expected):
        ap.error("unexpected checkpoint")
    for name,record in done.items():
        if (list(expected[name])!=record["task"] or not record["files"]
                or any(digest(out/f)!=h for f,h in record["files"].items())):
            ap.error("checkpoint verification failed for "+name)
    if done:
        summarize(out,done)
    if args.seed_fixtures and args.resume:
        for abandoned in out.glob("seed-fixtures-*"):
            if abandoned.is_dir() and not abandoned.is_symlink():
                shutil.rmtree(abandoned)
    fixture_scope = tempfile.TemporaryDirectory(prefix="seed-fixtures-", dir=out) if args.seed_fixtures else nullcontext(args.fixture_dir)
    with fixture_scope as fixtures:
        for i,(name,task) in enumerate(expected.items(),1):
            if name in done:
                continue
            need=int(args.reserve_gib*2**30)+task[2]*4096
            if shutil.disk_usage(out).free<need:
                raise SystemExit(f"{name} needs {need} bytes including reserve. Free space and use --resume.")
            print(f"[{i}/{len(tasks)}] {name}",flush=True)
            if task[0]=="bulk":
                # Reuse the inner ledger after interruption within a bulk task.
                folder=out/name
                folder.mkdir(exist_ok=args.resume)
            else:
                folder=Path(tempfile.mkdtemp(prefix=name+"-",dir=out))
            start=time.monotonic()
            files,capacity=execute(args,task,sdks,folder,fixtures)
            done[name]={"task":task,"seconds":time.monotonic()-start,"capacity":capacity,
                        "files":{str(p.relative_to(out)):digest(p) for p in files}}
            save(ledger,done)
            summarize(out,done)
    if identity["sdks"]!={a:provenance(r) for a,r in sdks.items()} or identity["drivers"]!={n:digest(HERE/n) for n in TOOLS}:
        raise SystemExit("SDK or driver changed during the run. Discard these results.")
    limits=[n for n,r in done.items() if r["capacity"]]
    save(out/"complete.json",{"tasks":len(done),"capacity":limits,
         "sha256":{p.name:digest(p) for p in (ledger,manifest,out/"summary.csv")}})
    print(f"Completed {len(done)} tasks, {len(limits)} with capacity limits. See {out}/summary.csv")
    if limits:
        raise SystemExit(75)


if __name__=="__main__":
    main()
