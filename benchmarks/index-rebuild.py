"""Matched encrypted file and simulated NOR offline index rebuilds."""
import argparse
import csv
import os
from pathlib import Path
import resource
import shutil
import subprocess
import sys
import tempfile
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--profile", choices=("ram32", "pc", "nor"), required=True)
parser.add_argument("--crypto", choices=("mbedtls", "openssl"))
parser.add_argument("--rows", type=int, required=True, help="number of seeded records")
parser.add_argument("--batch", type=int, help="maximum rows per rebuild step")
parser.add_argument("--bytes", type=int, help="maximum bytes per rebuild step")
parser.add_argument("--repetitions", type=int, default=3)
parser.add_argument("--interrupt-after", type=int, default=0,
                    help="exit and reopen after this many committed steps (file profiles)")
parser.add_argument("--sdk-root", type=Path, default=Path.cwd(), help="prebuilt SDK checkout")
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
batch = args.batch if args.batch is not None else (64 if args.profile == "pc" else 20)
budget = args.bytes if args.bytes is not None else (1024 * 1024 if args.profile == "pc" else 32768)
crypto = args.crypto or ("mbedtls" if args.profile == "ram32" else "openssl")
if not (2 <= args.rows <= 10000000 and 1 <= batch <= 65536 and
        1 <= budget <= 64 * 1024 * 1024 and args.repetitions >= 1 and args.interrupt_after >= 0):
    parser.error("invalid rows, batch, bytes, repetitions or interrupt count")
if args.profile == "pc" and crypto != "openssl":
    parser.error("PC profile requires the unpooled OpenSSL module; use ram32 for paired crypto")
if args.profile == "nor" and (crypto != "openssl" or args.interrupt_after):
    parser.error("NOR harness uses its compiled crypto provider and cannot resume a process exit")
module = "pool-mbedtls" if crypto == "mbedtls" else "pool"
cpath = "./build/host/?.so;;" if args.profile == "pc" else f"./build/host/{module}/?.so;./build/host/?.so;;"
env = dict(os.environ, LUA_CPATH=cpath)
script = str(Path(__file__).resolve().with_suffix(".lua"))
fields = ("cutover_ns", "downtime_ns", "cutover_engine_bytes", "engine_bytes",
          "cutover_engine_syncs", "engine_syncs", "native_peak_bytes", "commits",
          "device_programs", "device_programmed_bytes", "device_erases", "device_flushes")


def cpu():
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    return usage.ru_utime + usage.ru_stime


def check_result(result):
    if result.returncode:
        sys.stderr.write(result.stderr)
        if any(code in result.stderr for code in ("PERSIST.SPACE_LIMIT", "PERSIST.FULL", "PERSIST.CAPACITY", "PERSIST.DIRTY_LIMIT")):
            print("Storage capacity exceeded", file=sys.stderr)
            raise SystemExit(75)
        raise SystemExit(result.returncode if result.returncode != 75 else 1)


args.output.parent.mkdir(parents=True, exist_ok=True)
# Exclusive creation prevents an accidental overwrite of prior evidence.
with tempfile.TemporaryDirectory(prefix="lp-index-") as directory, args.output.open("x", newline="") as output:
    root = Path(directory)
    key = root / "key"
    with os.fdopen(os.open(key, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
        f.write(os.urandom(32))

    def run(path, mode, action="run"):
        if args.profile == "nor":
            command = ["build/host/index-nor", script, str(root / "base"), str(key), mode]
        else:
            command = ["build/host/runner", script, str(path), str(key), mode]
        return subprocess.run(command + [str(args.rows), str(batch), str(budget),
                              args.profile, action, str(args.interrupt_after)],
                              env=env, cwd=args.sdk_root.resolve(), text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    seed = run(root / "base", "seed")
    check_result(seed)
    writer = csv.writer(output)
    writer.writerow(("profile", "crypto", "rows", "batch", "budget_bytes", "trial", "mode",
                     *fields, "lua_peak_bytes", "rss_bytes", "initial_bytes", "final_bytes",
                     "cpu_seconds", "process_wall_seconds", "interruptions", "verified_rows"))
    for trial in range(args.repetitions):
        modes = ("sorted", "direct") if trial % 2 else ("direct", "sorted")
        for mode in modes:
            path = root / "working"
            if args.profile != "nor":
                shutil.copyfile(root / "base", path)
            start, cpu_start = time.monotonic(), cpu()
            result = run(path, mode, "interrupt" if args.interrupt_after else "run")
            partial = None
            if result.returncode == 76 and args.interrupt_after:
                partial = next(line.split(",")[1:] for line in result.stdout.splitlines()
                               if line.startswith("PARTIAL,"))
                result = run(path, mode, "resume")
            check_result(result)
            elapsed, cpu_seconds = time.monotonic() - start, cpu() - cpu_start
            measurements = {line.split(",")[0]: line.split(",")[1:]
                            for line in result.stdout.splitlines() if "," in line}
            values = list(map(int, measurements["REBUILD"]))
            rss, lua_peak = map(int, measurements["MEM"][:2])
            if partial:
                ns, issued, syncs, peak, commits, lua = map(int, partial)
                values[0] += ns
                values[1] += ns
                values[2] += issued
                values[3] += issued
                values[4] += syncs
                values[5] += syncs
                values[6] = max(values[6], peak)
                values[7] += commits
                lua_peak = max(lua_peak, lua)
            verified = int(measurements["VERIFIED"][0])
            assert verified == args.rows
            writer.writerow((args.profile, crypto, args.rows, batch, budget, trial + 1, mode,
                             *values, lua_peak, rss, (root / "base").stat().st_size,
                             path.stat().st_size if path.exists() else (root / "base").stat().st_size,
                             f"{cpu_seconds:.6f}", f"{elapsed:.6f}", int(partial is not None), verified))
            output.flush()
