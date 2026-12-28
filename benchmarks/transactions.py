"""Sequential, resumable bulk transaction study. See --help for size and disk controls."""
import argparse
import csv
import hashlib
import json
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
SIZES = {"smoke": (25, 300), "full": (1, 20, 25, 100, 256, 257, 500, 1000, 10000),
         "extended": (10000, 100000, 1000000)}
FIELDS = ("provider", "size", "operation", "mode", "chunk", "status", "code",
          "elapsed_ns", "verified_rows", "changed_rows", "rss_bytes", "lua_peak_bytes",
          "sqlite_peak_bytes", "native_peak_bytes", "native_written_bytes", "disk_bytes", "native_syncs", "native_reads")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_json(path, data):
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")
    tmp.replace(path)


def provenance():
    files = set((ROOT / "persist").rglob("*.lua"))
    files |= set((ROOT / "native").glob("*.[ch]")) | set((ROOT / "native").glob("*.inc"))
    files |= {ROOT / p for p in ("benchmarks/transactions.py", "benchmarks/transactions.lua",
             "benchmarks/transactions.c", "platform/host/build.sh", "platform/host/binding.c",
             "build/host/runner", "build/host/lp_native.so", "build/host/lp_lmdb.so",
             "build/host/pool/lp_native.so", "build/host/pool-mbedtls/lp_native.so")}
    hashes = {str(p.relative_to(ROOT)): digest(p) for p in sorted(files) if p.is_file()}
    return {"contract": 2, "platform": platform.platform(), "machine": platform.machine(),
            "dirty": bool(subprocess.check_output(["git", "status", "--porcelain"])),
            "python": platform.python_version(), "sources_and_modules": hashes,
            "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()}


def compile_sqlite():
    binary = ROOT / "build/host/transactions-sqlite"
    binary.parent.mkdir(parents=True, exist_ok=True)
    flags = shlex.split(subprocess.check_output(["pkg-config", "--cflags", "--libs", "sqlite3"], text=True))
    subprocess.run([os.environ.get("CC", "cc"), "-O2", "-Wall", "-Wextra",
                    "benchmarks/transactions.c", *flags, "-o", str(binary)], check=True)
    return binary


def disk_size(folder):
    return sum(p.stat().st_size for p in folder.rglob("*") if p.is_file() and p.name!="key")


def run_case(folder, provider, size, operation, mode, chunk, binary):
    db, key = folder / "store", folder / "key"
    if provider in ("mbedtls", "openssl"):
        fd = os.open(key, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(os.urandom(32))
    if provider == "c":
        cmd = [str(binary), str(db), str(key), operation, mode, str(size), str(chunk)]
    else:
        cmd = ["build/host/runner", "benchmarks/transactions.lua", provider,
               str(db), str(key), operation, mode, str(size), str(chunk)]
    result = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, check=True)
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
    if provider in ("native", "mbedtls", "openssl"):
        syncs, reads = map(int, counters[0])
    values = (provider, size, operation, mode, chunk if mode=="progressive" else "", status, code, int(elapsed), int(count),
              int(changed), int(rss), int(lua), int(sql), int(native), int(written), disk_size(folder), syncs, reads)
    return dict(zip(FIELDS, values))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", choices=SIZES, default="smoke")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--providers", default=",".join(PROVIDERS))
    parser.add_argument("--sizes", help="Comma-separated positive row counts. Up to 100000000.")
    parser.add_argument("--chunk", type=int, default=25)
    parser.add_argument("--include-auto", action="store_true",
                        help="Also run native jobs with automatic chunk sizing. Update seeds always use 25 rows.")
    parser.add_argument("--resume", action="store_true", help="Skip verified completed cases with identical provenance.")
    parser.add_argument("--reserve-gib", type=float, default=1.0, help="Free space to retain.")
    parser.add_argument("--bytes-per-row", type=int, default=4096, help="Conservative disk estimate per row.")
    args = parser.parse_args()
    os.chdir(ROOT)
    providers = args.providers.split(",")
    try:
        sizes = tuple(map(int, args.sizes.split(","))) if args.sizes else SIZES[args.suite]
    except ValueError:
        parser.error("invalid sizes")
    if (not providers or len(set(providers)) != len(providers) or any(p not in PROVIDERS for p in providers)
            or not sizes or len(set(sizes)) != len(sizes) or min(sizes) < 1 or max(sizes) > 100000000
            or not 1 <= args.chunk <= 100000000 or args.reserve_gib < 0 or args.bytes_per_row < 1):
        parser.error("invalid providers, sizes, chunk or disk controls")
    out = (args.output or Path("build/benchmarks/transactions") / args.suite).resolve()
    out.mkdir(parents=True, exist_ok=True)
    prov = provenance()
    config = {"suite": args.suite, "providers": providers, "sizes": list(sizes),
              "chunk": args.chunk, "automatic": args.include_auto, "reserve_gib": args.reserve_gib, "bytes_per_row": args.bytes_per_row}
    manifest = out / "environment.json"
    checkpoint = out / "cases.json"
    if manifest.exists() or checkpoint.exists():
        if not args.resume:
            parser.error("output already exists; use --resume or a new output directory")
        if not manifest.exists() or json.loads(manifest.read_text()) != {"config": config, "provenance": prov}:
            parser.error("resume provenance or configuration differs")
        rows = json.loads(checkpoint.read_text()) if checkpoint.exists() else []
    else:
        write_json(manifest, {"config": config, "provenance": prov})
        rows = []
    cases = [(p, n, op, mode) for n in sizes for p in providers
             for op in ("insert", "update") for mode in ("atomic", "progressive", "automatic")
             if mode != "automatic" or (args.include_auto and p in ("native", "mbedtls", "openssl"))]
    keys = [(r["provider"], r["size"], r["operation"], r["mode"]) for r in rows]
    if len(set(keys)) != len(keys) or keys != cases[:len(keys)]:
        parser.error("checkpoint does not match the expected case sequence")
    binary = compile_sqlite() if "c" in providers else None
    for index, case in enumerate(cases):
        if index < len(rows):
            continue
        provider, size, operation, mode = case
        available = shutil.disk_usage(out).free
        required = int(args.reserve_gib * 2**30) + size * args.bytes_per_row
        if available < required:
            raise SystemExit(f"Disk preflight blocked {case}: {available} free, {required} required bytes")
        print(f"[{index+1}/{len(cases)}] {provider} {size} {operation} {mode}", flush=True)
        # A stopped case is rerun from scratch. Completed cases remain checkpointed.
        with tempfile.TemporaryDirectory(prefix="transaction-case-", dir=out) as tmp:
            row = run_case(Path(tmp), *case, args.chunk, binary)
        rows.append(row)
        write_json(checkpoint, rows)
        print(f"  {row['status']} {row['code']} {row['elapsed_ns']/1e9:.3f}s", flush=True)
    csv_path = out / "cases.csv"
    with csv_path.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)
    write_json(out / "complete.json", {"cases": len(rows), "cases_sha256": digest(checkpoint),
                                      "csv_sha256": digest(csv_path), "environment_sha256": digest(manifest)})


if __name__ == "__main__":
    main()
