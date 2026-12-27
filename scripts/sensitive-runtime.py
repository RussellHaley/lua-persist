#!/usr/bin/env python3
"""Build the optional Sensitive host interface against the test key authority."""
import argparse
import csv
import datetime
import json
import os
import platform
import statistics
from pathlib import Path
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("mode", choices=("check", "sanitize", "profile"), nargs="?", default="check")
parser.add_argument("--trials", type=int, default=8, help="fresh processes per provider and GC mode in profile mode")
parser.add_argument("--arena-bytes", type=int, default=8*1024*1024,
    help="bounded host-only arena size for profile mode (default: 8 MiB)")
parser.add_argument("--pkg-config", default=os.environ.get("PKG_CONFIG", "pkg-config"))
parser.add_argument("--lua-source", type=Path, help="optional directory with upstream Lua onelua.c")
args = parser.parse_args()


def pkg(*options):
    return shlex.split(subprocess.check_output([args.pkg_config, *options], text=True))


def bundle():
    code = ["local modules={}"]
    for path in sorted((ROOT / "persist").rglob("*.lua")):
        name = "persist" if path == ROOT / "persist/init.lua" else ".".join(path.relative_to(ROOT).with_suffix("").parts)
        code.extend([f'modules["{name}"]=function(...)', path.read_text(), "end"])
    code.append((ROOT / "spec/sdk/sensitive-runtime.lua").read_text())
    payload = "\n".join(code).encode()
    lines = [",".join(map(str, payload[start:start + 32])) + "," for start in range(0, len(payload), 32)]
    return "static const unsigned char sensitive_bundle[]={\n" + "\n".join(lines) + "\n};\n"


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
    (out / "sensitive_bundle.inc").write_text(bundle())
    flags = ["-O1", "-g"] if args.mode == "sanitize" else ["-O2"]
    if args.mode == "sanitize":
        flags.extend(["-fsanitize=address,undefined", "-fno-omit-frame-pointer"])
    if args.mode == "profile":
        if args.arena_bytes < 4096 or args.arena_bytes % 4096:
            parser.error("--arena-bytes must be a positive multiple of 4096")
        flags.append(f"-DLP_SENSITIVE_PROFILE_ARENA={args.arena_bytes}")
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
    if args.mode == "profile":
        if args.trials < 1:
            parser.error("--trials must be positive")
        destination = build / "sensitive"
        destination.mkdir(exist_ok=True)
        rows = []
        expected = ["open", "deny", "point", "update100", "close"]
        for trial in range(1, args.trials + 1):
            for provider in (("mbedtls", "openssl") if trial % 2 else ("openssl", "mbedtls")):
              for gc in (1, 2):
                with tempfile.TemporaryDirectory(prefix=f"profile-{provider}-{gc}-", dir=destination) as work:
                    output = subprocess.check_output([
                        out / ("runtime-" + provider), Path(work) / "sensitive.lpt", "profile", str(gc),
                    ], text=True, timeout=600, env=dict(os.environ, UBSAN_OPTIONS="halt_on_error=1"))
                    lines = output.splitlines()
                    if not lines or lines[-1] != "PASS":
                        raise RuntimeError(f"Sensitive profile failed for {provider} GC {gc}")
                    usage = next(line.split(",") for line in lines if line.startswith("USAGE,"))
                    mem = lines[-2].split(",")
                    times = [line.split(",") for line in lines if line.startswith("TIME,")]
                    if [fields[1] for fields in times] != expected or len(mem) != 5:
                        raise RuntimeError("invalid Sensitive profile output")
                    file_bytes = (Path(work) / "sensitive.lpt").stat().st_size
                    for fields in times:
                        rows.append([trial, provider, gc, fields[1], *map(int, fields[2:]),
                            int(mem[1]), *map(int, usage[2:]), file_bytes])
                    print(f"trial {trial} {provider} gc {gc}", flush=True)
        fields = "trial provider gc operation n total_ns p50_ns p95_ns p99_ns max_ns rss_bytes arena_reserved arena_live arena_peak arena_rejected longest_scan file_bytes".split()
        with (destination / "runtime-trials.csv").open("w") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(fields)
            writer.writerows(rows)
        environment = {
            "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
            "dirty": bool(subprocess.check_output(["git", "status", "--porcelain"], text=True).strip()),
            "os": platform.platform(), "python": platform.python_version(),
            "utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "arena_bytes": args.arena_bytes,
            "mbedtls_revision": mbed_revision,
            "build_commands": compile_commands,
        }
        (destination / "runtime-environment.json").write_text(json.dumps(environment, indent=2) + "\n")
        print("provider gc operation p50_us p95_us arena_peak_MiB file_MiB")
        for provider in ("mbedtls", "openssl"):
            for gc in (1, 2):
                for operation in expected:
                    selected = [row for row in rows if row[1] == provider and row[2] == gc and row[3] == operation]
                    p50 = statistics.median(row[6] for row in selected) / 1000
                    p95 = statistics.median(row[7] for row in selected) / 1000
                    peak = statistics.median(row[13] for row in selected) / 1048576
                    size = statistics.median(row[16] for row in selected) / 1048576
                    print(f"{provider} {gc} {operation} {p50:.3f} {p95:.3f} {peak:.3f} {size:.3f}")
        print(f"PASS {len(rows)} current Sensitive runtime phases")
    else:
        for provider in ("mbedtls", "openssl"):
            print(f"Sensitive {provider}", flush=True)
            subprocess.run([out / ("runtime-" + provider), out / ("sensitive-" + provider + ".lpt")],
                           env=dict(os.environ, UBSAN_OPTIONS="halt_on_error=1"), check=True)
