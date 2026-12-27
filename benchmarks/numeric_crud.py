"""Numeric CRUD study. Run from the SDK root after building the host runner.

python3 benchmarks/numeric_crud.py [--quick]
Outputs build/benchmarks/types/{trials.csv,environment.json}; quick uses a
separate types-quick directory. Full runs 7 rotations of 12 fresh processes.
No timing runs should overlap builds or other benchmarks. Main-file logical
length excludes auxiliary files. RSS and Lua allocator peaks cover the process.
"""
import argparse
import csv
import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import tempfile

ENGINES = ["sqlite", "lmdb", "compact", "lz4", "mbedtls", "aes"]
PAIRS = [(engine, kind) for engine in ENGINES for kind in ("integer", "float")]
OPS = {"get": 500, "latest20": 100, "many100": 40,
       "create1": 100, "update1": 100, "delete1": 100}
FIELDS = ("trial order engine kind operation n total_ns p50_ns p95_ns p99_ns "
          "max_ns rss_bytes lua_peak_bytes sqlite_peak_bytes native_peak_pages "
          "seeded_bytes updated_bytes deleted_bytes").split()


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def command(*args):
    return subprocess.check_output(args, text=True).strip()


def require(test, message):
    if not test:
        raise ValueError(message)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--quick", action="store_true")
    args = parser.parse_args()
    out = Path("build/benchmarks") / ("types-quick" if args.quick else "types")
    out.mkdir(parents=True, exist_ok=True)
    sources = [Path("benchmarks/numeric_crud.py"), Path("benchmarks/numeric_crud.lua"),
               *map(Path, ("build/host/runner", "build/host/lp_native.so",
                           "build/host/pool/lp_native.so", "build/host/pool-mbedtls/lp_native.so", "build/host/lp_lmdb.so"))]
    hashes = {str(p): digest(p) for p in sources}
    n, repetitions = (1000, 1) if args.quick else (10000, 7)
    meta = dict(contract=1, population=n, trials=repetitions, sources=hashes,
                revision=command("git", "rev-parse", "HEAD"),
                dirty=bool(command("git", "status", "--porcelain")),
                os=platform.platform(), machine=platform.machine(),
                cpu=command("sysctl", "-n", "machdep.cpu.brand_string")
                    if platform.system() == "Darwin" else platform.machine(),
                libraries={name: command("pkg-config", "--modversion", name)
                           for name in ("lua", "sqlite3", "openssl", "libzstd")},
                python=platform.python_version(),
                utc=datetime.datetime.now(datetime.timezone.utc).isoformat())
    partial = out / "trials.partial"
    with partial.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(FIELDS)
        for trial in range(repetitions):
            # Rotate engines and alternate subtype order within each pair.
            engines = ENGINES[trial % len(ENGINES):] + ENGINES[:trial % len(ENGINES)]
            for position, engine in enumerate(engines):
                kinds = ("integer", "float") if trial % 2 == 0 else ("float", "integer")
                for offset, kind in enumerate(kinds):
                    print(trial + 1, engine, kind, flush=True)
                    with tempfile.TemporaryDirectory(dir=out) as directory:
                        path, key = Path(directory) / "db", Path(directory) / "key"
                        with open(os.open(key, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as f:
                            f.write(os.urandom(32))
                        lines = subprocess.check_output(
                            ["build/host/runner", "benchmarks/numeric_crud.lua", engine, kind,
                             path, key, str(n)], text=True, timeout=600).splitlines()
                    require(lines.pop() == "PASS", lines)
                    mem = lines.pop().split(",")
                    require(mem[0] == "MEM" and len(mem) == 5, mem)
                    sizes = {}
                    times = {}
                    for line in lines:
                        tag, name, *values = line.split(",")
                        if tag == "SIZE":
                            require(name not in sizes and len(values) == 1, line)
                            sizes[name] = int(values[0])
                        else:
                            require(tag == "TIME" and name not in times and len(values) == 6, line)
                            times[name] = list(map(int, values))
                    require(set(sizes) == {"seeded", "updated", "deleted"}, sizes)
                    require(set(times) == set(OPS), times)
                    for op, count in OPS.items():
                        samples, total, p50, p95, p99, worst = times[op]
                        require(samples == count and 0 < p50 <= p95 <= p99 <= worst <= total,
                                (op, times[op]))
                        writer.writerow([trial + 1, position * 2 + offset + 1, engine, kind,
                                         op, *times[op], *map(int, mem[1:]),
                                         *(sizes[k] for k in ("seeded", "updated", "deleted"))])
                    stream.flush()
    require(hashes == {str(p): digest(p) for p in sources}, "benchmark changed during run")
    meta["sha256"] = digest(partial)
    partial.replace(out / "trials.csv")
    (out / "environment.json").write_text(json.dumps(meta, indent=2) + "\n")


if __name__ == "__main__":
    main()
