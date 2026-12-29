"""Matched encrypted file and simulated NOR offline index rebuilds."""
import argparse
import csv
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--profile", choices=("ram32", "pc", "nor"), required=True)
parser.add_argument("--rows", type=int, required=True)
parser.add_argument("--batch", type=int)
parser.add_argument("--bytes", type=int)
parser.add_argument("--repetitions", type=int, default=3)
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
batch = args.batch or (64 if args.profile == "pc" else 20)
budget = args.bytes or (1024 * 1024 if args.profile == "pc" else 32768)
module = "build/host/pool-mbedtls" if args.profile == "ram32" else "build/host"
env = dict(os.environ, LUA_CPATH=f"./{module}/?.so;;")
fields = ("cutover_ns", "downtime_ns", "cutover_engine_bytes", "engine_bytes",
          "cutover_engine_syncs", "engine_syncs", "native_peak_bytes", "commits",
          "device_programs", "device_programmed_bytes", "device_erases", "device_flushes")

args.output.parent.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(prefix="lp-index-") as directory, args.output.open("w", newline="") as output:
    root = Path(directory)
    key = root / "key"
    with os.fdopen(os.open(key, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
        f.write(os.urandom(32))

    def run(path, mode):
        if args.profile == "nor":
            command = ["build/host/index-nor", "benchmarks/index-rebuild.lua",
                       str(root / "base"), str(key), mode]
        else:
            command = ["build/host/runner", "benchmarks/index-rebuild.lua",
                       str(path), str(key), mode]
        return subprocess.check_output(command + [str(args.rows), str(batch),
                                                  str(budget), args.profile], env=env, text=True)

    run(root / "base", "seed")
    writer = csv.writer(output)
    writer.writerow(("profile", "rows", "batch", "budget_bytes", "trial", "mode",
                     *fields, "lua_peak_bytes", "rss_bytes", "initial_bytes", "final_bytes"))
    for trial in range(args.repetitions):
        modes = ("sorted", "direct") if trial % 2 else ("direct", "sorted")
        for mode in modes:
            path = root / "working"
            if args.profile != "nor":
                shutil.copyfile(root / "base", path)
            measurements = {line.split(",")[0]: line.split(",")[1:]
                            for line in run(path, mode).splitlines()}
            rss, lua_peak, *_ = measurements["MEM"]
            writer.writerow((args.profile, args.rows, batch, budget, trial + 1, mode,
                             *measurements["REBUILD"], lua_peak, rss, (root / "base").stat().st_size,
                             path.stat().st_size if path.exists() else (root / "base").stat().st_size))
            output.flush()
