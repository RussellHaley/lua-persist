#!/usr/bin/env python3
"""Build disposable Mac host fixtures and run paired encrypted LPS3 trials."""
import argparse
import csv
import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MBED_REV = "82e69999f91126589a28b70dd75b69fbcabe2711"
MBED = ROOT / "build/study/deps/mbedtls"
LZ4 = ROOT / "build/study/deps/lz4/lib"
MODULES = ("aes", "gcm", "block_cipher", "platform_util", "constant_time")


def run(args, **kwargs):
    return subprocess.run([str(a) for a in args], check=True, text=True, **kwargs)


def output(args):
    return run(args, stdout=subprocess.PIPE).stdout.strip()


def flags(*args):
    return shlex.split(output(["pkg-config", *args]))


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def build(dest):
    cc = shlex.split(os.environ.get("CC", "cc"))
    common = ["-O2", "-fPIC", "-Wall", "-Wextra", *flags("--cflags", "lua", "sqlite3", "openssl", "libzstd"),
              "-I" + str(LZ4), "-DLZ4_MEMORY_USAGE=12"]
    bundle = ["-bundle", "-undefined", "dynamic_lookup"]
    libs = flags("--libs", "sqlite3", "openssl", "libzstd")
    lua = flags("--libs", "lua")
    run([*cc, *common, ROOT/"benchmarks/crypto_stack_runner.c", *lua, "-pthread", "-o", dest/"runner"])
    run([*cc, *common, "-c", LZ4/"lz4.c", "-o", dest/"lz4.o"])
    run([*cc, *common, *bundle, "-DLP_FRAMES", "-DLP_HOST_TRANSFORMS",
         ROOT/"native/tree.c", ROOT/"platform/host/binding.c", dest/"lz4.o",
         *libs, "-o", dest/"lp_native.so"])
    # Match the staged handset source list and minimal configuration exactly.
    objects = []
    for name in MODULES:
        obj = dest / (name + ".o")
        run([*cc, *common, "-fstack-usage", '-DMBEDTLS_CONFIG_FILE="lp_mbed_config.h"',
             "-I" + str(ROOT/"native"), "-I" + str(MBED/"include"),
             "-I" + str(MBED/"library"), "-c", MBED/"library"/(name+".c"), "-o", obj])
        objects.append(obj)
    run([*cc, *common, "-fstack-usage", '-DMBEDTLS_CONFIG_FILE="lp_mbed_config.h"',
         "-I" + str(ROOT/"native"), "-I" + str(MBED/"include"), "-c",
         ROOT/"benchmarks/crypto_provider.c", "-o", dest/"crypto_provider.o"])
    run([*cc, *bundle, dest/"crypto_provider.o", *objects, *libs, "-o", dest/"crypto_provider.so"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rows", type=int, default=1000)
    parser.add_argument("--trials", type=int, default=7)
    parser.add_argument("--output", type=Path, default=ROOT/"build/benchmarks/crypto-provider")
    args = parser.parse_args()
    if platform.system() != "Darwin":
        raise SystemExit("This driver targets macOS.")
    if args.rows < 1000 or args.rows % 25 or args.trials < 1:
        raise SystemExit("Use at least 1000 rows, divisible by 25, and one trial.")
    if output(["git", "-C", MBED, "rev-parse", "HEAD"]) != MBED_REV:
        raise SystemExit("Mbed TLS checkout does not match handset pin.")
    if output(["git", "-C", MBED, "status", "--porcelain"]):
        raise SystemExit("Mbed TLS checkout is not clean.")
    sources = [ROOT/p for p in ("benchmarks/crypto_provider.py", "benchmarks/crypto_provider.c",
               "benchmarks/crypto_workload.lua", "benchmarks/crypto_stack_runner.c", "benchmarks/workloads/runner.c",
               "benchmarks/workloads/meter.h", "native/tree.c", "native/frames.inc",
               "native/lp_mbed_config.h", "platform/host/binding.c")]
    hashes = {str(p.relative_to(ROOT)): digest(p) for p in sources}
    args.output.mkdir(parents=True, exist_ok=True)
    records = []
    with tempfile.TemporaryDirectory(prefix="lp-crypto-") as temp:
        work = Path(temp)
        build(work)
        # Compiler stack-usage files describe individual static frames only.
        stack = {p.name: p.read_text() for p in work.glob("*.su")}
        env = dict(os.environ, LUA_PATH=f"{ROOT}/?.lua;{ROOT}/?/init.lua;;",
                   LUA_CPATH=f"{work}/?.so;;")
        for trial in range(1, args.trials + 1):
            order = ("mbedtls", "openssl") if trial % 2 else ("openssl", "mbedtls")
            for position, provider in enumerate(order, 1):
                db = work / f"{provider}-{trial}.db"
                print(f"Trial {trial} {provider}", flush=True)
                result = run([work/"runner", ROOT/"benchmarks/crypto_workload.lua",
                              provider, db, args.rows, trial], cwd=ROOT, env=env,
                             stdout=subprocess.PIPE, timeout=1800).stdout
                lines = result.splitlines()
                stack_row = lines.pop().split(",")
                if len(stack_row) != 3 or stack_row[0] != "STACK" or not 0 < int(stack_row[1]) < int(stack_row[2]):
                    raise RuntimeError(f"Invalid stack watermark: {stack_row}")
                if not lines or lines[-1] != "PASS":
                    raise RuntimeError(f"{provider} did not complete: {result}")
                times = [line.split(",") for line in lines if line.startswith("TIME,")]
                resources = [line.split(",") for line in lines if line.startswith("RESOURCE,")]
                memory = [line.split(",") for line in lines if line.startswith("MEM,")]
                provider_stats = [line.split(",") for line in lines if line.startswith("PROVIDER,")]
                if not times or not resources or len(memory) != 1 or len(memory[0]) != 5 or any(len(row) != 8 for row in times):
                    raise RuntimeError(f"Invalid records: {result}")
                records.append(dict(trial=trial, position=position, provider=provider,
                                    times=times, resources=resources,
                                    memory=dict(zip(("rss_peak_bytes", "lua_peak_bytes", "sql_peak_bytes", "pages"), map(int, memory[0][1:]))),
                                    provider_stats=provider_stats,
                                    stack_used_bytes=int(stack_row[1]), stack_reserved_bytes=int(stack_row[2]),
                                    final_file_bytes=db.stat().st_size))
    if hashes != {str(p.relative_to(ROOT)): digest(p) for p in sources}:
        raise RuntimeError("Sources changed during benchmark.")
    meta = dict(contract="crypto-lps3-v1", utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
                revision=output(["git", "-C", ROOT, "rev-parse", "HEAD"]),
                dirty=bool(output(["git", "-C", ROOT, "status", "--porcelain"])),
                os=platform.platform(), machine=platform.machine(), mbedtls_revision=MBED_REV,
                compiler=output([*shlex.split(os.environ.get("CC", "cc")), "--version"]).splitlines()[0],
                openssl=output(["pkg-config", "--modversion", "openssl"]),
                lua=output(["pkg-config", "--modversion", "lua"]),
                rows=args.rows, trials=args.trials, sources=hashes, stack_usage=stack,
                stack_method="Runtime watermark of a 256 KiB colored pthread stack; includes library calls and profiling.",
                static_stack_limit="Compiler per-function frames for provider/Mbed only; excludes library call chains.")
    (args.output/"environment.json").write_text(json.dumps(meta, indent=2)+"\n")
    (args.output/"trials.json").write_text(json.dumps(records, indent=2)+"\n")
    with (args.output/"times.csv").open("w", newline="") as f:
        writer = csv.writer(f, lineterminator="\n")
        writer.writerow("trial position provider operation n total_ns p50_ns p95_ns p99_ns max_ns".split())
        for record in records:
            for row in record["times"]:
                writer.writerow([record[k] for k in ("trial", "position", "provider")] + row[1:])
    print(f"PASS {len(records)} paired runs; results in {args.output}")


if __name__ == "__main__":
    main()
