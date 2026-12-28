#!/usr/bin/env python3
"""Build the optional Sensitive host interface against the test key authority."""
import argparse
import csv
import datetime
import hashlib
import json
import os
import platform
import statistics
from pathlib import Path
import shlex
import subprocess
import tempfile

from sensitive_bundle import MODULES, bundle

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("mode", choices=("check", "sanitize", "profile", "qualify"), nargs="?", default="check")
parser.add_argument("--trials", type=int, default=8, help="fresh processes per provider, GC and budget")
parser.add_argument("--arena-bytes", type=int, help="single arena size in bytes, multiple of 4096")
parser.add_argument("--budgets-kib", type=int, nargs="+", help="qualification arena sizes in KiB")
parser.add_argument("--pkg-config", default=os.environ.get("PKG_CONFIG", "pkg-config"))
parser.add_argument("--lua-source", type=Path, help="optional directory with upstream Lua onelua.c")
args = parser.parse_args()
if args.trials < 1:
    parser.error("--trials must be positive")
if args.mode == "qualify":
    if args.arena_bytes is not None:
        parser.error("use --budgets-kib with qualify")
    budgets = [n*1024 for n in (args.budgets_kib or [384,448,512,1024])]
else:
    if args.budgets_kib is not None:
        parser.error("--budgets-kib requires qualify")
    default = 8*1024*1024 if args.mode == "profile" else 1024*1024
    budgets = [default if args.arena_bytes is None else args.arena_bytes]
    if args.mode in ("check", "sanitize") and args.arena_bytes is None:
        budgets.insert(0, 448*1024)
if any(n < 4096 or n % 4096 or n > 256*1024*1024 for n in budgets) or len(set(budgets)) != len(budgets):
    parser.error("supply unique arena sizes in multiples of 4096 bytes up to 256 MiB")
if args.mode != "profile" and max(budgets) >= 8*1024*1024:
    parser.error("correctness probes deliberately exceed the arena with an 8 MiB allocation")


def pkg(*options):
    return shlex.split(subprocess.check_output([args.pkg_config, *options], text=True))


build = ROOT / "build"
build.mkdir(exist_ok=True)
lz4 = build / "study/deps/lz4/lib"
if not (lz4 / "lz4.c").is_file():
    raise SystemExit("Run make host first to stage the pinned LZ4 source")
mbed = build / "study/deps/mbedtls"
mbed_revision = "82e69999f91126589a28b70dd75b69fbcabe2711"
if not (mbed / "library/gcm.c").is_file():
    raise SystemExit("Run make host first to stage the pinned Mbed TLS source")
if (subprocess.check_output(["git", "-C", mbed, "rev-parse", "HEAD"], text=True).strip() != mbed_revision
        or subprocess.check_output(["git", "-C", mbed, "status", "--porcelain"], text=True).strip()):
    raise SystemExit("Mbed TLS source does not match the clean pinned revision")

packages = ["sqlite3", "openssl", "libzstd"]
lua_flags, lua_sources, lua_libs = [], [], []
if args.lua_source:
    lua_source = args.lua_source.resolve()
    if not (lua_source / "onelua.c").is_file():
        parser.error("--lua-source needs a Lua source directory containing onelua.c")
    lua_flags = ["-DMAKE_LIB", "-I" + str(lua_source)]
    lua_sources = [str(lua_source / "onelua.c")]
    lua_libs = ["-lm"]
else:
    packages.insert(0, "lua")

with tempfile.TemporaryDirectory(prefix="sensitive-runtime-", dir=build) as tmp:
    out = Path(tmp)
    (out / "sensitive_bundle.inc").write_text(bundle(ROOT))
    flags = ["-O1", "-g"] if args.mode == "sanitize" else ["-O2"]
    if args.mode == "sanitize":
        flags.extend(["-fsanitize=address,undefined", "-fno-omit-frame-pointer"])
    flags.append(f"-DLP_SENSITIVE_PROFILE_ARENA={max(budgets)}")
    if args.mode != "profile":
        allocator = out / "arena-check"
        subprocess.run([os.environ.get("CC", "cc"), "-std=c11", "-Wall", "-Wextra", "-Werror",
                        *flags, "-Inative", "spec/sdk/sensitive-arena.c", "-o", allocator], check=True)
        subprocess.run([allocator], env=dict(os.environ, UBSAN_OPTIONS="halt_on_error=1"), check=True)
    common_command = [
        os.environ.get("CC", "cc"), "-std=gnu11", "-Wall", "-Wextra", "-Werror",
        *flags, "-DLP_SENSITIVE", "-DLP_FRAMES", "-DLP_HOST_TRANSFORMS",
        "-DLP_INTERNAL_RAM32", "-DLP_RAM32_HOST_TEST", "-DLZ4_MEMORY_USAGE=12",
        "-I" + str(out), "-Inative", "-I" + str(lz4),
        *lua_flags, *pkg("--cflags", *packages),
        "spec/sdk/sensitive-runtime.c", "native/sensitive.c", "native/tree.c", str(lz4 / "lz4.c"),
        *lua_sources, *pkg("--libs", *packages), *lua_libs,
    ]
    mbed_sources = [str(mbed / "library" / (name + ".c")) for name in
                    ("aes", "gcm", "block_cipher", "platform_util", "constant_time")]
    compile_commands = {}
    for provider in ("mbedtls", "openssl"):
        provider_flags = [] if provider == "openssl" else [
            "-DLP_TEST_MBEDTLS", '-DMBEDTLS_CONFIG_FILE="lp_mbed_config.h"',
            "-I" + str(mbed / "include"), "-I" + str(mbed / "library"), *mbed_sources]
        command = [*common_command, *provider_flags, "-o", str(out / ("runtime-" + provider))]
        compile_commands[provider] = command
        subprocess.run(command, check=True)
    providers = ("mbedtls", "openssl")
    destination = build / "sensitive"
    expected = [("open", 1), ("deny", 1000), ("point", 1000), ("update100", 100), ("close", 1)]
    rows = []

    def execute(provider, budget, gc=None):
        with tempfile.TemporaryDirectory(prefix=provider+"-", dir=out) as folder:
            store = Path(folder) / "sensitive.lpt"
            cmd = [out / ("runtime-" + provider), store]
            if gc is not None:
                cmd.extend(["profile", str(gc)])
            env = dict(os.environ, LP_TEST_ARENA_BYTES=str(budget), UBSAN_OPTIONS="halt_on_error=1")
            run = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, env=env, timeout=600)
            if run.returncode:
                print(run.stdout, flush=True)
                raise RuntimeError(f"Sensitive {provider} GC {gc} failed at {budget} bytes")
            if gc is None:
                print(run.stdout, end="", flush=True)
                if "PASS combined Sensitive" not in run.stdout or "PASS Sensitive independent" not in run.stdout:
                    raise RuntimeError("missing combined or isolated Sensitive check")
                return
            lines = run.stdout.splitlines()
            if not lines or lines[-1] != "PASS":
                raise RuntimeError("missing Sensitive profile completion")
            usage = next(line.split(",") for line in lines if line.startswith("USAGE,"))
            mem = lines[-2].split(",")
            times = [line.split(",") for line in lines if line.startswith("TIME,")]
            if ([(f[1], int(f[2])) for f in times] != expected or len(mem) != 5 or
                    len(usage) != 13 or int(usage[1]) != gc or int(usage[2]) != budget):
                raise RuntimeError("invalid Sensitive profile output")
            if args.mode != "profile" and int(usage[5]):
                raise RuntimeError(f"unexpected allocator rejection at {budget} bytes, {provider} GC {gc}")
            for f in times:
                rows.append([trial, provider, gc, f[1], *map(int, f[2:8]), int(mem[1]), *map(int, usage[2:7]),
                             store.stat().st_size, int(f[8]), *map(int, usage[7:])])

    if args.mode != "profile":
        for budget in budgets:
            for provider in providers:
                print(f"Sensitive {provider} {budget//1024} KiB", flush=True)
                execute(provider, budget)
                if args.mode in ("check", "sanitize"):
                    trial = 1
                    for gc in (1, 2):
                        execute(provider, budget, gc)
                    print("PASS 1000 denied calls, 1000 reads and 100 updates per GC without allocation failures")
    if args.mode in ("profile", "qualify"):
        destination.mkdir(exist_ok=True)
        for trial in range(1, args.trials + 1):
            for budget in budgets if trial % 2 else reversed(budgets):
                for provider in providers if trial % 2 else reversed(providers):
                    for gc in (1, 2) if trial % 2 else (2, 1):
                        execute(provider, budget, gc)
            print(f"trial {trial} complete", flush=True)
        fields = ("trial provider gc operation n total_ns p50_ns p95_ns p99_ns max_ns rss_bytes "
                  "arena_reserved arena_live arena_peak arena_rejected longest_scan file_bytes "
                  "cpu_ns occupied peak_occupied free_bytes largest_free gc_steps full_collections").split()
        prefix = "runtime" if args.mode == "profile" else "qualification"
        with (destination / (prefix + "-trials.csv")).open("w") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(fields)
            writer.writerows(rows)
        environment = {
            "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
            "dirty": bool(subprocess.check_output(["git", "status", "--porcelain"], text=True).strip()),
            "os": platform.platform(), "python": platform.python_version(),
            "lua": str(args.lua_source) if args.lua_source else pkg("--modversion", "lua")[0],
            "openssl": pkg("--modversion","openssl")[0],
            "utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "arena_bytes": budgets[0] if len(budgets)==1 else budgets,
            "mbedtls_revision": mbed_revision, "build_commands": compile_commands,
            "inputs": {str(p):
                       hashlib.sha256(p.read_bytes()).hexdigest() for p in
                       [*sorted(Path("native").glob("sensitive*")), *sorted(Path("spec/sdk").glob("sensitive*")),
                        Path("scripts/sensitive-runtime.py"), Path("scripts/sensitive_bundle.py")]},
            "bundle_sha256": hashlib.sha256((out / "sensitive_bundle.inc").read_bytes()).hexdigest(),
            "module_source_bytes": sum((ROOT / path).stat().st_size for _, path in MODULES),
            "modules": [name for name, _ in MODULES],
            "executable_bytes": {p: (out / ("runtime-" + p)).stat().st_size for p in providers},
        }
        (destination / (prefix + "-environment.json")).write_text(json.dumps(environment, indent=2) + "\n")
        print("KiB provider gc operation p50_us p95_us p99_us cpu_us_per_op peak_occupied_KiB")
        for budget in budgets:
            for provider in providers:
                for gc in (1, 2):
                    for operation, n in expected:
                        selected = [row for row in rows if row[1:4]==[provider,gc,operation] and row[11]==budget]
                        if len(selected)!=args.trials:
                            raise RuntimeError("missing Sensitive trial")
                        values = [statistics.median(row[i] for row in selected)/1000 for i in (6,7,8,17)]
                        values[-1] /= n
                        values.append(max(row[19] for row in selected)/1024)
                        print(budget//1024, provider, gc, operation, *(f"{v:.3f}" for v in values))
        print(f"PASS {len(rows)} Sensitive runtime phases")
