#!/usr/bin/env python3
"""Standalone paired security-mode measurements, separate from matched CRUD."""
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

from crypto_provider import build, MBED, MBED_REV

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
OUT = Path("build/benchmarks/security")
FIELDS = "mode provider trial order operation n total_ns p50_ns p95_ns p99_ns max_ns rss_bytes lua_bytes file_bytes".split()
OPERATIONS = {
    "standard": ("point", "projected", "batch100", "ordered20", "insert100", "update100", "delete100", "reopen"),
    "private": ("point", "projected", "batch100", "ordered20", "insert100", "update100", "delete100", "deny", "reopen"),
    "secret": ("invoke", "deny", "reopen"),
}
COUNTS = dict(point=1000, projected=1000, batch100=100, ordered20=100,
              insert100=100, update100=100, delete100=100, deny=1000, reopen=20, invoke=1000)
PROVIDERS = ("mbedtls", "openssl")


def command(*args):
    return sp.check_output(args, text=True).strip()


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def source_digests():
    paths = set(map(Path, (
        "benchmarks/security.lua", "benchmarks/security.py",
        "benchmarks/crypto_provider.py", "benchmarks/crypto_provider.c",
        "benchmarks/crypto_stack_runner.c", "benchmarks/workloads/runner.c",
        "benchmarks/workloads/meter.h", "platform/host/build.sh",
        "platform/host/binding.c",
    )))
    for pattern in ("native/*.c", "native/*.h", "native/*.inc", "persist/**/*.lua"):
        paths.update(Path().glob(pattern))
    return {str(path): digest(path) for path in sorted(paths)}


def schedule(trial):
    # Alternate the provider order and the order of the two encrypted modes.
    providers = PROVIDERS if trial % 2 == 0 else PROVIDERS[::-1]
    modes = ("standard", "private") if trial % 2 == 0 else ("private", "standard")
    return [(mode, provider) for mode in modes for provider in providers] + [("secret", "inert")]


def run_case(mode, provider, work, fixture):
    env = dict(os.environ, LUA_PATH=f"{ROOT}/?.lua;{ROOT}/?/init.lua;;",
               LUA_CPATH=f"{ROOT}/build/host/pool/?.so;{fixture}/?.so;;")
    db = Path(work) / "db"
    output = sp.check_output([
        "build/host/runner", "benchmarks/security.lua", mode, str(db), provider,
    ], env=env, text=True, timeout=600)
    lines = output.splitlines()
    if not lines or lines.pop() != "PASS":
        raise RuntimeError(f"{mode}/{provider} did not complete")
    mem = lines.pop().split(",")
    if len(mem) != 5 or mem[0] != "MEM" or min(map(int, mem[1:])) < 0:
        raise RuntimeError(f"invalid memory record: {mem}")
    times, states = [], []
    for line in lines:
        fields = line.split(",")
        if fields[0] == "TIME":
            times.append(fields)
        elif fields[0] == "STATE":
            if len(fields) != 4 or min(map(int, fields[2:])) <= 0:
                raise RuntimeError(f"invalid state record: {fields}")
            states.append(fields[1])
        else:
            raise RuntimeError(f"unexpected output: {line}")
    expected = list(OPERATIONS[mode])
    if [row[1] for row in times] != expected or states != expected:
        raise RuntimeError(f"invalid operations for {mode}/{provider}")
    file_bytes = db.stat().st_size if mode != "secret" else 0
    if mode == "secret" and db.exists():
        raise RuntimeError("secret provider unexpectedly created a store")
    result = []
    for row in times:
        if len(row) != 8:
            raise RuntimeError(f"invalid timing record: {row}")
        n, total, p50, p95, p99, maximum = map(int, row[2:])
        if (n != COUNTS[row[1]] or not 0 < p50 <= p95 <= p99 <= maximum <= total
                or total > maximum * n):
            raise RuntimeError(f"invalid timing values: {row}")
        result.append([row[1], n, total, p50, p95, p99, maximum,
                       *map(int, mem[1:3]), file_bytes])
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--quick", action="store_true", help="one trial instead of seven")
    args = parser.parse_args()
    if platform.system() != "Darwin":
        raise SystemExit("The paired host fixture targets macOS.")
    for required in ("build/host/runner", "build/host/pool/lp_native.so"):
        if not Path(required).is_file():
            raise SystemExit(f"Missing {required}; run make host first")
    if command("git", "-C", str(MBED), "rev-parse", "HEAD") != MBED_REV:
        raise SystemExit("Mbed TLS checkout does not match the pinned revision.")
    if command("git", "-C", str(MBED), "status", "--porcelain"):
        raise SystemExit("Mbed TLS checkout is not clean.")

    OUT.mkdir(parents=True, exist_ok=True)
    meta = dict(
        contract="security-v2", revision=command("git", "rev-parse", "HEAD"),
        dirty=bool(command("git", "status", "--porcelain")), os=platform.platform(),
        cpu=command("sysctl", "-n", "machdep.cpu.brand_string"), python=platform.python_version(),
        compiler=command(os.environ.get("CC", "cc"), "--version").splitlines()[0],
        utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
        libraries={name: command("pkg-config", "--modversion", name)
                   for name in ("lua", "sqlite3", "libzstd", "openssl")},
        mbedtls_revision=MBED_REV, sources=source_digests(),
    )
    rows = []
    trials = 1 if args.quick else 7
    with tempfile.TemporaryDirectory(prefix="fixture-", dir=OUT) as fixture:
        fixture = Path(fixture).resolve()
        build(fixture)
        meta["modules"] = {name: digest(path) for name, path in {
            "runner": "build/host/runner", "native": "build/host/pool/lp_native.so",
            "crypto_provider": fixture / "crypto_provider.so",
        }.items()}
        for trial in range(trials):
            for position, (mode, provider) in enumerate(schedule(trial), 1):
                print(f"trial {trial + 1} {mode} {provider}", flush=True)
                with tempfile.TemporaryDirectory(dir=OUT) as work:
                    for row in run_case(mode, provider, work, fixture):
                        rows.append([mode, provider, trial + 1, position, *row])
    if source_digests() != meta["sources"]:
        raise RuntimeError("benchmark sources changed during the run")
    partial = OUT / "trials.partial"
    with partial.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(FIELDS)
        writer.writerows(rows)
    meta["sha256"] = digest(partial)
    partial.replace(OUT / "trials.csv")
    (OUT / "environment.json").write_text(json.dumps(meta, indent=2) + "\n")

    print("mode provider operation p50_us p95_us rss_MiB file_MiB")
    for mode, operations in OPERATIONS.items():
        for provider in (PROVIDERS if mode != "secret" else ("inert",)):
            for operation in operations:
                selected = [row for row in rows if row[0:2] == [mode, provider] and row[4] == operation]
                p50 = statistics.median(row[7] for row in selected) / 1000
                p95 = statistics.median(row[8] for row in selected) / 1000
                rss = statistics.median(row[11] for row in selected) / 1048576
                size = statistics.median(row[13] for row in selected) / 1048576
                print(f"{mode} {provider} {operation} {p50:.3f} {p95:.3f} {rss:.3f} {size:.3f}")
    print(f"PASS {len(rows)} security-mode phases")


if __name__ == "__main__":
    main()
