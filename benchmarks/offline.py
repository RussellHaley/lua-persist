"""Run only in an exclusive benchmark window. Separate from contract v2."""
import argparse
import json
import os
from pathlib import Path
import random
import resource
import subprocess
import tempfile
import time

p = argparse.ArgumentParser()
p.add_argument("--rows", type=int, choices=(10000, 100000), required=True)
p.add_argument("--output", type=Path, required=True)
p.add_argument("--crypto", choices=("mbedtls", "openssl"), default="mbedtls")
args = p.parse_args()
args.output.parent.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(prefix="lp-offline-") as tmp:
    root = Path(tmp)
    key = root / "key"
    fd = os.open(key, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    os.write(fd, os.urandom(32))
    os.close(fd)
    rng = random.Random(732)
    fixture = root / "bodies"
    fixture.write_bytes(b"".join(
        (rng.randbytes(96).hex()[:96] if i % 4 == 0 else
         ("Meet at station %d, bring the keys. " % i).ljust(96, " ")).encode()
        for i in range(64)))
    pool = "pool-mbedtls" if args.crypto == "mbedtls" else "pool"
    env = dict(os.environ, LUA_CPATH=f"./build/host/{pool}/?.so;;", LP_BENCH_CRYPTO=args.crypto)
    def command(mode):
        return ["lua", "benchmarks/offline.lua", mode, str(root / "db"),
                str(key), str(args.rows), str(fixture)]
    subprocess.run(command("seed"), env=env, check=True)
    initial = (root / "db").stat().st_size
    peak_disk = initial
    start = time.monotonic()
    child = subprocess.Popen(command("run"), env=env, stdout=subprocess.PIPE,
                             text=True)
    while child.poll() is None:
        peak_disk = max(peak_disk, sum(f.stat().st_size for f in root.iterdir()
                                      if f.name.startswith("db") and f.is_file()))
        time.sleep(0.05)
    stdout, _ = child.communicate()
    elapsed = time.monotonic() - start
    if child.returncode:
        raise SystemExit(f"maintenance failed: {child.returncode}")
    final = sum(f.stat().st_size for f in root.iterdir()
                if f.name.startswith("db") and f.is_file())
    result = dict(rows=args.rows, provider=args.crypto, revision=subprocess.check_output(
        ["git", "rev-parse", "HEAD"], text=True).strip(),
        configuration="encrypted LPS3 AES-256-GCM LZ4 RAM32, 20 rows, journal-free",
        downtime_seconds=elapsed, initial_bytes=initial, final_bytes=final,
        sampled_peak_combined_bytes=max(peak_disk, final),
        sampled_scratch_above_initial=max(peak_disk, final)-initial,
        child_maxrss=resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss,
        maxrss_units="bytes on macOS; KiB on Linux; includes seed child",
        output=stdout.splitlines(),
        limitations="Single process trial; disk sampled at 50ms; no physical write or hardware barriers measured. Source frozen throughout. No queue or journal workload.")
    args.output.write_text(json.dumps(result, indent=2) + "\n")
