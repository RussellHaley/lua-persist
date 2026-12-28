"""Compare checked close with trusted retirement on encrypted LPS3 RAM32.

Run from the SDK root after make host. The candidate is the current persist/
source, captured before timing starts. The baseline defaults to the last
pre-cleanup commit. Both arms use the same host runner and native module.
"""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / "build/host/runner"
MODULES = {"mbedtls": ROOT / "build/host/pool-mbedtls/lp_native.so",
           "openssl": ROOT / "build/host/pool/lp_native.so"}
WORKLOAD = ROOT / "benchmarks/retire.lua"
RESULTS = ROOT / "build/benchmarks/retire"
PHASES = ("read", "update", "cleanup")
ARMS = ("baseline", "candidate")
TRIALS = 7


def git(*args):
    return sp.check_output(["git", *args], cwd=ROOT, text=True).strip()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def source_manifest(root):
    return {str(path.relative_to(root)): digest(path)
            for path in sorted((root / "persist").rglob("*.lua"))}


def trial(mode, source, scratch, provider):
    with tempfile.TemporaryDirectory(dir=scratch) as work:
        key = Path(work) / "key"
        db = Path(work) / "db"
        with os.fdopen(os.open(key, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as out:
            out.write(os.urandom(32))
        lines = sp.check_output([RUNNER, WORKLOAD, mode, source, db, key],
                                cwd=ROOT, text=True, timeout=120, env=dict(os.environ, LP_BENCH_CRYPTO=provider)).splitlines()
        if len(lines) != 6 or lines[-1] != "PASS":
            raise ValueError(f"{mode}: invalid output {lines}")
        mem, rss, lua, sql, dirty = lines[3].split(",")
        native_label, native = lines[4].split(",")
        if (mem, native_label, sql) != ("MEM", "NATIVE", "0") or min(map(int, [rss, lua, native])) <= 0:
            raise ValueError(f"{mode}: invalid resource markers")
        for phase, line in zip(PHASES, lines):
            marker, operation, *samples = line.split(",")
            n, total, p50, p95, p99, maximum = map(int, samples)
            if (marker, operation, n) != ("TIME", phase, 100) or not 0 < p50 <= p95 <= p99 <= maximum <= total:
                raise ValueError(f"{mode}: invalid timing row {line}")
            yield (phase, n, total, p50, p95, p99, maximum, rss, lua, native, dirty, db.stat().st_size)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default="4159055")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{7,40}", args.baseline):
        parser.error("use a baseline commit ID")
    baseline = git("rev-parse", "--verify", args.baseline + "^{commit}")
    RESULTS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=RESULTS) as work:
        scratch = Path(work)
        base = scratch / "baseline"
        head = scratch / "candidate"
        base.mkdir()
        archive = scratch / "persist.tar"
        sp.run(["git", "archive", "-o", archive, baseline, "persist"], cwd=ROOT, check=True)
        sp.run(["tar", "-xf", archive, "-C", base], check=True)
        shutil.copytree(ROOT / "persist", head / "persist")
        controls = [RUNNER, *MODULES.values(), WORKLOAD, Path(__file__).resolve()]
        hashes = {str(path.relative_to(ROOT)): digest(path) for path in controls}
        env = {
            "baseline": baseline,
            "candidate_parent": git("rev-parse", "HEAD"),
            "baseline_sources": source_manifest(base),
            "candidate_sources": source_manifest(head),
            "shared_artifacts_sha256": hashes,
            "platform": platform.platform(),
            "machine": platform.machine(),
            "lua": sp.check_output(["lua", "-v"], text=True, stderr=sp.STDOUT).strip(),
            "trials_per_arm": TRIALS,
            "seed_rows": 1000,
            "cycles_per_trial": 100,
            "cache_pages": 32,
            "dirty_limit": 34,
            "pool_reserved_bytes": 384 * 1024,
        }
        results = []
        for index in range(TRIALS):
            providers = ("mbedtls", "openssl") if index % 2 == 0 else ("openssl", "mbedtls")
            for provider in providers:
                order = ARMS if index % 2 == 0 else ARMS[::-1]
                for position, arm in enumerate(order, start=1):
                    source = base if arm == "baseline" else head
                    results.extend((index + 1, position, arm, *row, provider)
                                   for row in trial(arm, source, scratch, provider))
                    print(f"PASS pair {index + 1} {provider} arm {arm}", flush=True)
        if hashes != {str(path.relative_to(ROOT)): digest(path) for path in controls}:
            raise RuntimeError("benchmark artifacts changed during the run")
        if env["candidate_sources"] != source_manifest(ROOT):
            raise RuntimeError("candidate Lua sources changed during the run")
        with (RESULTS / "trials.csv").open("w") as out:
            writer = csv.writer(out, lineterminator="\n")
            writer.writerow(("pair", "order", "arm", "phase", "n", "total_ns", "p50_ns", "p95_ns",
                             "p99_ns", "max_ns", "rss_bytes", "lua_peak_bytes", "native_peak_bytes",
                             "dirty_peak_pages", "final_file_bytes", "provider"))
            writer.writerows(results)
        (RESULTS / "environment.json").write_text(json.dumps(env, indent=2) + "\n")


if __name__ == "__main__":
    main()
