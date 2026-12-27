#!/usr/bin/env python3
"""Security-mode host measurements. Separate from matched contract v2."""
import argparse
import csv
import datetime
import hashlib
import json
import os
import platform
import statistics
import subprocess as sp
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
OUT = Path("build/benchmarks/security")
OUT.mkdir(parents=True, exist_ok=True)
FIELDS = "mode trial order operation n total_ns p50_ns p95_ns p99_ns max_ns rss_bytes lua_bytes file_bytes".split()
OPERATIONS = {
    "standard": ("point", "projected", "batch100", "ordered20", "insert100", "update100", "delete100", "reopen"),
    "private": ("point", "projected", "batch100", "ordered20", "insert100", "update100", "delete100", "deny", "reopen"),
    "secret": ("invoke", "deny", "reopen"),
}
SOURCES = [
    Path("benchmarks/security.lua"), Path("benchmarks/security.py"),
    Path("platform/host/build.sh"), Path("native/tree.c"), Path("native/sensitive.c"),
    Path("persist/init.lua"), Path("persist/access.lua"), Path("persist/failure.lua"),
]


def command(*args):
    return sp.check_output(args, text=True).strip()


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def source_digests():
    return {str(path): digest(path) for path in SOURCES}


def encrypted(mode, work):
    pipe_read, pipe_write = os.pipe()
    os.write(pipe_write, os.urandom(96))
    os.close(pipe_write)
    env = dict(os.environ,
        LP_TEST_FD=str(pipe_read),
        LUA_CPATH="build/ram32/probe/?.so",
        LUA_PATH="build/ram32/probe/?.lua;build/ram32/probe/?/init.lua")
    try:
        return sp.check_output([
            "build/ram32/runner", "benchmarks/security.lua", mode, str(Path(work)/"db"), "lab",
        ], env=env, pass_fds=(pipe_read,), text=True, timeout=600)
    finally:
        os.close(pipe_read)


def secret(work):
    return sp.check_output([
        "build/host/runner", "benchmarks/security.lua", "secret", str(Path(work)/"db"), str(Path(work)/"key"),
    ], text=True, timeout=600)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--quick", action="store_true", help="one trial instead of seven")
    args = parser.parse_args()
    for required in ("build/host/runner", "build/ram32/runner", "build/ram32/probe/lp_native.so"):
        if not Path(required).is_file():
            raise SystemExit(f"Missing {required}; run make host and python3 scripts/ram32.py check probe first")

    meta = dict(
        contract="security-v1", revision=command("git", "rev-parse", "HEAD"),
        dirty=bool(command("git", "status", "--porcelain")), os=platform.platform(),
        cpu=command("sysctl", "-n", "machdep.cpu.brand_string") if platform.system() == "Darwin" else platform.machine(),
        python=platform.python_version(), compiler=command(os.environ.get("CC", "cc"), "--version").splitlines()[0],
        utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
        libraries={name: command("pkg-config", "--modversion", name) for name in ("lua", "sqlite3", "libzstd", "openssl")},
        sources=source_digests(),
    )
    rows = []
    trials = 1 if args.quick else 7
    modes = ["standard", "private", "secret"]
    for trial in range(trials):
        order = modes[trial % len(modes):] + modes[:trial % len(modes)]
        for position, mode in enumerate(order, 1):
            print(f"trial {trial + 1} {mode}", flush=True)
            with tempfile.TemporaryDirectory(dir=OUT) as work:
                output = encrypted(mode, work) if mode != "secret" else secret(work)
                lines = output.splitlines()
                if not lines or lines[-1] != "PASS":
                    raise RuntimeError(f"{mode} did not complete")
                mem = lines[-2].split(",")
                if len(mem) != 5 or mem[0] != "MEM":
                    raise RuntimeError(f"invalid memory record: {mem}")
                times = [line.split(",") for line in lines[:-2] if line.startswith("TIME,")]
                expected = OPERATIONS[mode]
                if [row[1] for row in times] != list(expected):
                    raise RuntimeError(f"invalid operations for {mode}: {[row[1] for row in times]}")
                file_bytes = (Path(work)/"db").stat().st_size if mode != "secret" else 0
                for fields in times:
                    values = list(map(int, fields[2:]))
                    if len(values) == 5:
                        n, total, p50, p95, maximum = values
                        p99 = -1
                    elif len(values) == 6:
                        n, total, p50, p95, p99, maximum = values
                    else:
                        raise RuntimeError(f"invalid timing record: {fields}")
                    rows.append([mode, trial + 1, position, fields[1], n, total, p50, p95, p99, maximum,
                        *map(int, mem[1:3]), file_bytes])

    if source_digests() != meta["sources"]:
        raise RuntimeError("benchmark sources changed during the run")
    partial = OUT/"trials.partial"
    with partial.open("w") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(FIELDS)
        writer.writerows(rows)
    meta["sha256"] = digest(partial)
    partial.replace(OUT/"trials.csv")
    (OUT/"environment.json").write_text(json.dumps(meta, indent=2)+"\n")

    print("mode operation p50_us p95_us rss_MiB file_MiB")
    for mode in modes:
        for operation in OPERATIONS[mode]:
            selected = [row for row in rows if row[0] == mode and row[3] == operation]
            p50 = statistics.median(row[6] for row in selected)/1000
            p95 = statistics.median(row[7] for row in selected)/1000
            rss = statistics.median(row[10] for row in selected)/1048576
            size = statistics.median(row[12] for row in selected)/1048576
            print(f"{mode} {operation} {p50:.3f} {p95:.3f} {rss:.3f} {size:.3f}")
    print(f"PASS {len(rows)} security-mode phases")


if __name__ == "__main__":
    main()
