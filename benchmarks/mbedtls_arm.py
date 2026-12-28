"""Compare the Mac ARM Mbed TLS module with software Mbed TLS and OpenSSL."""
import argparse
import csv
import itertools
import json
import os
from pathlib import Path
import platform
import random
import subprocess as sp
import tempfile

from read_profile import FIELDS as PROFILE_FIELDS, measure
from run import check, command, counts, dependency_revisions, digest, source_hashes

RUNNER = "build/host/runner"
MODULES = {
    "software": "build/host/pool-mbedtls-software/lp_native.so",
    "arm": "build/host/pool-mbedtls-arm/lp_native.so",
    "openssl": "build/host/pool/lp_native.so",
}
PROFILE = "benchmarks/getmany_profile.lua"
SHIM = """package.loaded.lp_native=assert(package.loadlib(arg[6],"luaopen_lp_native"))()
dofile("benchmarks/workloads/bulk.lua")
"""
FIELDS = ("size trial position provider operation n total_ns p50_ns p95_ns p99_ns max_ns "
          "rss_bytes lua_bytes native_peak_bytes disk_bytes").split()


def run(*args):
    return sp.check_output([RUNNER, *args], text=True, timeout=1200).splitlines()


def timed_crud(shim, engine, db, size, key, fixture, module):
    output = run(shim, engine, db, size, key, fixture, module)
    check(output.pop() == "PASS", engine)
    mem = output.pop().split(",")
    tree = output.pop().split()
    check(len(mem) == 5 and mem[0] == "MEM" and len(tree) == 4 and tree[0] == "TREE", engine)
    expected = counts(size)
    check(len(output) == len(expected), size)
    for line, (name, n) in zip(output, expected.items()):
        tag, phase, *raw = line.split(",")
        num, total, p50, p95, p99, worst = map(int, raw)
        check(tag == "TIME" and phase == name and num == n, line)
        check(0 < p50 <= p95 <= p99 <= worst <= total, line)
        yield [phase, *raw, mem[1], mem[2], tree[3], db.stat().st_size]


def write(path, fields, rows):
    with path.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(fields)
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=Path("build/benchmarks/mbedtls-arm"))
    parser.add_argument("--smoke", action="store_true")
    parser.add_argument("--size", choices=("base", "large"))
    args = parser.parse_args()
    if args.smoke and args.size:
        parser.error("--smoke uses its own 1,000-row fixture")
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        parser.error("this benchmark requires Apple Silicon")
    if not all(Path(path).is_file() for path in MODULES.values()):
        parser.error("run make host on an Apple Silicon Mac with AES and PMULL")
    out = args.output
    out.mkdir(parents=True, exist_ok=True)
    fixtures = out / "bodies"
    rng = random.Random(732)
    fixtures.write_bytes(b"".join(
        (rng.randbytes(96).hex()[:96] if i % 4 == 0 else
         ("Meet at station %d, bring the keys. " % i).ljust(96, " ")).encode()
        for i in range(64)))
    orders = list(itertools.permutations(MODULES))
    sources = source_hashes()
    sources.update({p: digest(p) for p in ("benchmarks/mbedtls_arm.py", PROFILE, "benchmarks/read_profile.py")})
    modules = {p: digest(p) for p in (*MODULES.values(), RUNNER)}
    check(modules[MODULES["arm"]] != modules[MODULES["software"]], "identical Mbed TLS modules")
    check("_mbedtls_aesce_gcm_mult" in command("nm", MODULES["arm"]), "missing ARM GCM implementation")
    meta = dict(contract="mbedtls-arm-v1", revision=command("git", "rev-parse", "HEAD"),
                dirty=bool(command("git", "status", "--porcelain")), os=platform.platform(),
                cpu=command("sysctl", "-n", "machdep.cpu.brand_string"), python=platform.python_version(),
                compiler=command("cc", "--version").splitlines()[0], sources=sources, modules=modules,
                libraries={name: command("pkg-config", "--modversion", name)
                           for name in ("lua", "sqlite3", "libzstd", "openssl")},
                dependencies=dependency_revisions(), fixture=digest(fixtures),
                schedule="all six permutations per workload and population")
    profile, crud = [], []
    with tempfile.TemporaryDirectory(dir=out) as work:
        base = Path(work)
        shim = base / "crud.lua"
        shim.write_text(SHIM)
        cases = (("small", 1000),) if args.smoke else (("base", 10000), ("large", 100000))
        for size, population in cases:
            if args.size and size != args.size:
                continue
            with tempfile.TemporaryDirectory(dir=base) as seed:
                db, key = Path(seed) / "db", Path(seed) / "key"
                key.touch(mode=0o600)
                key.write_bytes(os.urandom(32))
                check(run(PROFILE, "seed", db, key, str(population), fixtures, "", MODULES["software"]) == ["PASS"], size)
                initial_disk = db.stat().st_size
                for trial, order in enumerate(orders[:1] if args.smoke else orders, 1):
                    for position, provider in enumerate(order, 1):
                        module = MODULES[provider]
                        phases = ("prekey_fetch", "api") if trial % 2 else ("api", "prekey_fetch")
                        for phase in phases:
                            rows = list(measure(PROFILE, phase, db, key, population, fixtures, "", module))
                            check(len(rows) == 1 and rows[0][:2] == [phase, 40], phase)
                            check(db.stat().st_size == initial_disk, "profile mutated input")
                            profile.append([population, trial, position, provider, *rows[0], initial_disk])
            for trial, order in enumerate(orders[:1] if args.smoke else orders, 1):
                for position, provider in enumerate(order, 1):
                    print(size, trial, provider, flush=True)
                    with tempfile.TemporaryDirectory(dir=base) as work:
                        db, key = Path(work) / "db", Path(work) / "key"
                        key.touch(mode=0o600)
                        key.write_bytes(os.urandom(32))
                        engine = "aes" if provider == "openssl" else "mbedtls"
                        for row in timed_crud(shim, engine, db, size, key, fixtures, MODULES[provider]):
                            crud.append([size, trial, position, provider, *row])
    outputs = {"page-fetch.csv": (PROFILE_FIELDS, profile), "crud.csv": (FIELDS, crud)}
    check(all(digest(p) == sha for p, sha in (sources | modules).items()), "benchmark inputs changed")
    for name, (fields, rows) in outputs.items():
        write(out / name, fields, rows)
    meta["sha256"] = {name: digest(out / name) for name in outputs}
    (out / "environment.json").write_text(json.dumps(meta, indent=2) + "\n")
    print(f"PASS {len(profile)} page-fetch phases and {len(crud)} CRUD phases")


if __name__ == "__main__":
    main()
