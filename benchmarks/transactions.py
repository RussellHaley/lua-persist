"""Sequential, resumable bulk transaction study. See --help for size and disk controls."""
import argparse
import csv
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import shlex
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
PROVIDERS = ("mbedtls", "openssl", "native", "lmdb", "sqlite", "c")
OPERATIONS = ("insert", "update")
MODES = ("atomic", "progressive", "automatic")
AUTOMATIC_PROVIDERS = ("native", "mbedtls", "openssl")
ENCRYPTED_PROVIDERS = ("mbedtls", "openssl")
SIZES = {"smoke": (25, 300), "full": (1, 20, 25, 100, 256, 257, 500, 1000, 10000),
         "extended": (10000, 100000, 1000000), "scale": (10000, 100000, 1000000, 10000000)}
FIELDS = ("provider", "size", "operation", "mode", "chunk", "status", "code",
          "elapsed_ns", "verified_rows", "changed_rows", "rss_bytes", "lua_peak_bytes",
          "sqlite_peak_bytes", "native_peak_bytes", "native_written_bytes", "disk_bytes", "native_syncs", "native_reads")
PHASE_FIELDS = ("seed_ns", "copy_ns", "verification_ns", "fixture_verification_ns")
METRICS = ("cpu_ns", "lua_growth_events", "lua_growth_bytes", "chunks_committed", "chunk_sample_stride", "lua_heap_before_bytes",
           "lua_heap_after_bytes", "lua_heap_after_gc_bytes", "lua_forced_gc_ns",
           "sqlite_heap_before_bytes", "sqlite_heap_after_bytes", "sqlite_cache_writes", "sqlite_cache_spills",
           "native_live_before_bytes", "native_live_after_bytes", "native_spills", "native_spill_bytes",
           "native_spill_rewrites", "native_buffered_spills", "native_buffered_reads", "native_elided_spills",
           "native_frame_bytes", "native_metadata_bytes", "native_cache_limit_pages", "native_dirty_limit_pages",
           "disk_before_bytes", "disk_after_operation_bytes")
CHUNK_FIELDS = ("chunk_samples", "chunk_p50_ns", "chunk_p95_ns", "chunk_p99_ns", "chunk_max_ns")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_json(path, data):
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")
    tmp.replace(path)


def provenance(sdk_root, sqlite):
    files = set((sdk_root / "persist").rglob("*.lua"))
    files |= set((sdk_root / "native").glob("*.[ch]")) | set((sdk_root / "native").glob("*.inc"))
    files |= {sdk_root / p for p in ("platform/host/build.sh", "platform/host/binding.c",
             "benchmarks/workloads/runner.c", "benchmarks/workloads/meter.h",
             "build/host/runner", "build/host/lp_native.so", "build/host/lp_lmdb.so",
             "build/host/pool/lp_native.so", "build/host/pool-mbedtls/lp_native.so")}
    hashes = {str(p.relative_to(sdk_root)): digest(p) for p in sorted(files) if p.is_file()}
    for p in ("transactions.py", "transactions.lua", "transactions.c", "alloc07.c"):
        hashes[f"benchmarks/{p}"] = digest(ROOT / "benchmarks" / p)
    git = ["git", "--no-optional-locks", "-C", str(sdk_root)]
    revision = subprocess.run([*git, "rev-parse", "HEAD"], capture_output=True, text=True)
    if revision.returncode == 0:
        dirty = bool(subprocess.check_output([*git, "status", "--porcelain"]))
    else:
        dirty = None
    return {"contract": 4, "platform": platform.platform(), "machine": platform.machine(),
            "dirty": dirty, "python": platform.python_version(), "sources_and_modules": hashes, "sqlite_c": sqlite,
            "revision": revision.stdout.strip() if revision.returncode == 0 else None}


def sqlite_build():
    compiler = os.environ.get("CC", "cc")
    return {"compiler": compiler,
            "compiler_version": subprocess.check_output([compiler, "--version"], text=True).splitlines()[0],
            "sqlite_version": subprocess.check_output(["pkg-config", "--modversion", "sqlite3"], text=True).strip(),
            "sqlite_flags": shlex.split(subprocess.check_output(["pkg-config", "--cflags", "--libs", "sqlite3"], text=True))}


def compile_monitor(output):
    flags = ["-bundle", "-undefined", "dynamic_lookup"] if platform.system()=="Darwin" else ["-shared"]
    headers = shlex.split(subprocess.check_output(["pkg-config", "--cflags", "lua"], text=True))
    spath = ROOT / "benchmarks/alloc07.c"
    subprocess.run([os.environ.get("CC","cc"), "-O2", "-fPIC", *flags, *headers, spath,
                    "-o", output / "alloc07.so"], check=True)


def compile_sqlite(output, build):
    binary = output / "transactions-sqlite"
    subprocess.run([build["compiler"], "-O2", "-Wall", "-Wextra", str(ROOT / "benchmarks/transactions.c"),
                    *build["sqlite_flags"], "-o", str(binary)], check=True)
    return binary


def disk_size(folder):
    return sum(p.stat().st_size for p in folder.rglob("*") if p.is_file() and p.name!="key")


def run_case(folder, provider, size, operation, mode, chunk, binary, sdk_root=ROOT, extended=False,
             profile="ram32", large_volume=False, fixture=None):
    db, key = folder / "store", folder / "key"
    copy_ns = 0
    if fixture is not None:
        copy_start = time.monotonic_ns()
        shutil.copyfile(fixture / "store", db)
        if provider in ENCRYPTED_PROVIDERS:
            # Reuse only disposable synthetic keys in this private run directory.
            with (fixture / "key").open("rb") as src:
                with os.fdopen(os.open(key, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as dst:
                    shutil.copyfileobj(src, dst)
        copy_ns = time.monotonic_ns() - copy_start
    elif provider in ENCRYPTED_PROVIDERS:
        fd = os.open(key, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(os.urandom(32))
    if provider == "c":
        cmd = [str(binary), str(db), str(key), operation, mode, str(size), str(chunk)]
    else:
        cmd = ["build/host/runner", str(ROOT / "benchmarks/transactions.lua"), provider,
               str(db), str(key), operation, mode, str(size), str(chunk),
               profile, "large" if large_volume else "default"]
    if extended:
        cmd.append("extended")
        if provider!="c":
            cmd.append(str(folder.parent / "alloc07.so"))
    env = os.environ.copy()
    env.pop("LP_BENCH_SEEDED", None)
    if fixture is not None:
        env["LP_BENCH_SEEDED"] = "1"
    result = subprocess.run(cmd, cwd=sdk_root, env=env, text=True, stdout=subprocess.PIPE, check=True)
    lines = result.stdout.splitlines()
    mem = [line.split(",") for line in lines if line.startswith("MEM,")]
    out = [line.split(",") for line in lines if line.startswith("RESULT,")]
    if len(mem) != 1 or len(out) != 1 or len(mem[0]) != 5 or len(out[0]) != 8:
        raise RuntimeError("unexpected worker output: " + result.stdout[-2000:])
    _, status, code, elapsed, count, changed, native, written = out[0]
    if status not in ("ok", "capacity", "seed_capacity"):
        raise RuntimeError("unknown worker status " + status)
    _, rss, lua, sql, _ = mem[0]
    counters = [line.split(",")[1:] for line in lines if line.startswith("IO,")]
    syncs, reads = ("", "")
    if provider in AUTOMATIC_PROVIDERS:
        syncs, reads = map(int, counters[0])
    values = (provider, size, operation, mode, chunk if mode=="progressive" else "", status, code, int(elapsed), int(count),
              int(changed), int(rss), int(lua), int(sql), int(native), int(written), disk_size(folder), syncs, reads)
    row = dict(zip(FIELDS, values))
    [phase] = [line.split(",") for line in lines if line.startswith("PHASE,")]
    _, seed_ns, verification_ns = phase
    row.update(seed_ns=int(seed_ns), copy_ns=copy_ns, verification_ns=int(verification_ns),
               fixture_verification_ns=0)
    if extended:
        for line in lines:
            if line.startswith("METRIC,"):
                _, name, value = line.split(",")
                if name not in METRICS or name in row:
                    raise RuntimeError("unexpected worker metric: " + line)
                row[name] = int(value)
        if (status != "seed_capacity") != ("cpu_ns" in row):
            raise RuntimeError("unexpected worker CPU measurement")
        samples = [line.split(",") for line in lines if line.startswith("TIME,chunk,")]
        if samples:
            [sample] = samples
            _, _, count, _, p50, p95, p99, worst = sample
            count = int(count)
            row.update(chunk_samples=count, chunk_max_ns=int(worst))
            for percentile, value, minimum in ((50, p50, 2), (95, p95, 20), (99, p99, 100)):
                if count >= minimum:
                    row[f"chunk_p{percentile}_ns"] = int(value)
    return row


def build_fixture(fixture, provider, size, chunk, binary, sdk_root, profile, large_volume):
    with fixture.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if fixture.exists():
            return None
        with tempfile.TemporaryDirectory(prefix="build-", dir=fixture.parent) as directory:
            staged = Path(directory) / "verified"
            staged.mkdir(mode=0o700)
            started = time.monotonic()
            seed = run_case(staged, provider, size, "seed", "atomic", chunk, binary,
                            sdk_root, profile=profile, large_volume=large_volume)
            if seed["status"] != "ok" or seed["verified_rows"] != size or seed["changed_rows"]:
                raise RuntimeError(f"Could not verify {provider} seed for {size} rows")
            expected = {"store", "key"} if provider in ENCRYPTED_PROVIDERS else {"store"}
            if {entry.name for entry in staged.iterdir()} != expected:
                raise RuntimeError(f"Unexpected files in closed {provider} seed")
            staged.rename(fixture)
            print(f"  built and verified {provider} fixture in {time.monotonic()-started:.3f}s", flush=True)
            return seed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", choices=SIZES, default="smoke")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--sdk-root", type=Path, default=ROOT, help="SDK checkout containing the built host runner and modules.")
    parser.add_argument("--providers", default=",".join(PROVIDERS))
    parser.add_argument("--sizes", help="Comma-separated positive row counts. Up to 100000000.")
    parser.add_argument("--operations", default=",".join(OPERATIONS), help="Comma-separated insert and update; update seeds are untimed.")
    parser.add_argument("--modes", help="Comma-separated atomic, progressive, and automatic. Only native providers run automatic jobs.")
    parser.add_argument("--chunk", type=int, default=25)
    parser.add_argument("--include-auto", action="store_true",
                        help="Also run native jobs with automatic chunk sizing. Update seeds always use 25 rows.")
    parser.add_argument("--profile", choices=("ram32", "pc"), default="ram32",
                        help="Encrypted profile. PC uses the general OpenSSL module with 256 cache pages and 64 dirty pages.")
    parser.add_argument("--large-volume", action="store_true",
                        help="Supply largeVolume=true to encrypted stores. Current encrypted builds already default to LPS3.")
    parser.add_argument("--extended-metrics", action="store_true",
                        help="Report CPU time, chunk latency, allocator state, forced GC and spill counters where available.")
    parser.add_argument("--resume", action="store_true", help="Skip verified completed cases with identical provenance.")
    parser.add_argument("--seed-fixtures", type=Path, help="Private directory for update fixtures.")
    fixture_mode = parser.add_mutually_exclusive_group()
    fixture_mode.add_argument("--prepare-fixtures", action="store_true", help="Build verified seeds without timing updates.")
    fixture_mode.add_argument("--require-fixtures", action="store_true", help="Use existing seeds and fail if any are missing.")
    parser.add_argument("--reserve-gib", type=float, default=1.0, help="Free space to retain.")
    parser.add_argument("--bytes-per-row", type=int, default=4096, help="Conservative disk estimate per row.")
    args = parser.parse_args()
    sdk_root = args.sdk_root.resolve()
    providers = args.providers.split(",")
    operations = args.operations.split(",")
    modes = args.modes.split(",") if args.modes is not None else list(MODES[:2])
    if args.include_auto and "automatic" not in modes:
        modes.append("automatic")
    try:
        sizes = tuple(map(int, args.sizes.split(","))) if args.sizes else SIZES[args.suite]
    except ValueError:
        parser.error("invalid sizes")
    for names, choices, label in ((providers, PROVIDERS, "providers"), (operations, OPERATIONS, "operations"),
                                  (modes, MODES, "modes")):
        if len(set(names)) != len(names) or any(name not in choices for name in names):
            parser.error(f"invalid {label}: {','.join(names)}")
    if (not sizes or len(set(sizes)) != len(sizes) or min(sizes) < 1 or max(sizes) > 100000000
            or not 1 <= args.chunk <= 100000000 or not math.isfinite(args.reserve_gib)
            or args.reserve_gib < 0 or args.bytes_per_row < 1):
        parser.error("invalid sizes, chunk or disk controls")
    cases = [(p, n, op, mode) for n in sizes for p in providers for op in operations for mode in modes
             if mode != "automatic" or p in AUTOMATIC_PROVIDERS]
    if not cases:
        parser.error("no supported provider and mode combinations")
    if (args.prepare_fixtures or args.require_fixtures) and args.seed_fixtures is None:
        parser.error("fixture preparation or reuse requires --seed-fixtures DIR")
    if args.seed_fixtures is not None:
        if operations != ["update"] or set(providers) - {"c", *AUTOMATIC_PROVIDERS}:
            parser.error("seed fixtures support only updates on c, native, mbedtls and openssl")
        fixture_root = args.seed_fixtures.resolve()
        if not fixture_root.is_dir() or fixture_root.stat().st_mode & 0o077:
            parser.error("seed fixtures need an existing private directory")
    if args.profile == "pc" and "mbedtls" in providers:
        parser.error("the host build supplies Mbed TLS only for --profile ram32; select --providers openssl,c for PC")
    if any(p != "c" for p in providers) and not (sdk_root / "build/host/runner").is_file():
        parser.error(f"host runner is missing from {sdk_root}")
    if args.profile == "ram32":
        for provider, module in (("mbedtls", "pool-mbedtls"), ("openssl", "pool")):
            if provider in providers and not (sdk_root / "build/host" / module / "lp_native.so").is_file():
                parser.error(f"{provider} RAM32 module is missing from {sdk_root}")
    out = (args.output or ROOT / "build/benchmarks/transactions" / args.suite).resolve()
    out.mkdir(parents=True, exist_ok=True)
    lock = (out / ".lock").open("a")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        parser.error(f"another benchmark is using {out}")
    sqlite = sqlite_build() if any(case[0] == "c" for case in cases) else None
    prov = provenance(sdk_root, sqlite)
    if args.seed_fixtures is not None:
        fingerprint = hashlib.sha256(json.dumps(prov, sort_keys=True).encode()).hexdigest()
        fixture_root /= fingerprint
        fixture_root.mkdir(mode=0o700, exist_ok=True)
    config = {"suite": args.suite, "providers": providers, "sizes": list(sizes),
              "operations": operations, "modes": modes, "extended_metrics": args.extended_metrics,
              "profile": args.profile, "large_volume": args.large_volume,
              "chunk": args.chunk, "automatic": "automatic" in modes,
              "reserve_gib": args.reserve_gib, "bytes_per_row": args.bytes_per_row}
    if args.seed_fixtures is not None:
        config["seed_fixtures"] = True
        if args.prepare_fixtures:
            config["prepare_fixtures"] = True
        if args.require_fixtures:
            config["require_fixtures"] = True
    manifest = out / "environment.json"
    checkpoint = out / "cases.json"
    if manifest.exists() or checkpoint.exists():
        if not args.resume:
            parser.error("output already exists; use --resume or a new output directory")
        if not manifest.exists() or json.loads(manifest.read_text()) != {"config": config, "provenance": prov}:
            parser.error("resume provenance or configuration differs")
        rows = json.loads(checkpoint.read_text()) if checkpoint.exists() else []
        for abandoned in out.glob("transaction-case-*"):
            if abandoned.is_dir() and not abandoned.is_symlink():
                shutil.rmtree(abandoned)
    else:
        write_json(manifest, {"config": config, "provenance": prov})
        rows = []
    keys = [(r["provider"], r["size"], r["operation"], r["mode"]) for r in rows]
    if len(set(keys)) != len(keys) or keys != cases[:len(keys)] or any(
            row["status"]=="ok" and (row["verified_rows"]!=row["size"] or
            (row["operation"]=="update" and row["changed_rows"]!=row["size"])) for row in rows):
        parser.error("checkpoint does not match the expected case sequence or row counts")
    if args.extended_metrics and any(case[0]!="c" for case in cases[len(rows):]):
        compile_monitor(out)
    binary = compile_sqlite(out, sqlite) if any(case[0] == "c" for case in cases[len(rows):]) else None
    def fixture_path(provider, size):
        volume = "large" if args.large_volume else "default"
        return fixture_root / f"{provider}-{size}-{args.profile}-{volume}"

    if args.prepare_fixtures:
        prepared = []
        for provider, size in dict.fromkeys((p, n) for p, n, _, _ in cases):
            fixture = fixture_path(provider, size)
            available = shutil.disk_usage(fixture_root).free
            if available < int(args.reserve_gib * 2**30) + size * args.bytes_per_row:
                raise SystemExit(f"Insufficient disk space to seed {provider} at {size} rows")
            seed = build_fixture(fixture, provider, size, args.chunk, binary, sdk_root,
                                 args.profile, args.large_volume)
            prepared.append({"provider": provider, "size": size, "fixture": str(fixture),
                             "seed_ns": seed["seed_ns"] if seed else 0,
                             "verification_ns": seed["verification_ns"] if seed else 0,
                             "reused": seed is None})
        write_json(out / "fixtures.json", prepared)
        return
    if args.require_fixtures:
        missing = [str(fixture_path(p,n)) for p,n in dict.fromkeys((p,n) for p,n,_,_ in cases)
                   if not fixture_path(p,n).is_dir()]
        if missing:
            parser.error("Missing prepared fixtures: " + ", ".join(missing))

    for index, case in enumerate(cases):
        if index < len(rows):
            continue
        provider, size, operation, mode = case
        available = shutil.disk_usage(out).free
        required = int(args.reserve_gib * 2**30) + size * args.bytes_per_row
        if available < required:
            raise SystemExit(f"Disk preflight blocked {case}: {available} free, {required} required bytes")
        print(f"[{index+1}/{len(cases)}] {provider} {size} {operation} {mode}", flush=True)
        fixture = None
        seed = None
        if args.seed_fixtures is not None:
            fixture = fixture_path(provider, size)
            if not args.require_fixtures:
                seed = build_fixture(fixture, provider, size, args.chunk, binary, sdk_root,
                                     args.profile, args.large_volume)
        # A stopped case gets a pristine database. Completed cases remain checkpointed.
        with tempfile.TemporaryDirectory(prefix="transaction-case-", dir=out) as tmp:
            row = run_case(Path(tmp), *case, args.chunk, binary, sdk_root, args.extended_metrics,
                           args.profile, args.large_volume, fixture)
        if seed is not None:
            row["seed_ns"] += seed["seed_ns"]
            row["fixture_verification_ns"] = seed["verification_ns"]
        rows.append(row)
        write_json(checkpoint, rows)
        print(f"  {row['status']} {row['code']} {row['elapsed_ns']/1e9:.3f}s", flush=True)
    csv_path = out / "cases.csv"
    with csv_path.open("w", newline="") as f:
        fields = FIELDS + PHASE_FIELDS
        if args.extended_metrics:
            fields += METRICS + CHUNK_FIELDS
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)
    write_json(out / "complete.json", {"cases": len(rows), "cases_sha256": digest(checkpoint),
                                      "csv_sha256": digest(csv_path), "environment_sha256": digest(manifest)})


if __name__ == "__main__":
    main()
