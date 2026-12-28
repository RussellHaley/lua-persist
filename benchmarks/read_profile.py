"""Run focused read and resident-decoder profiles from the host SDK checkout."""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import platform
import random
import statistics
import subprocess
import tempfile

PHASES = ("api", "fetch", "prekey_fetch", "resident_wrapped", "resident_direct", "api_direct")
DECODE = ("integer_scalar", "float_scalar", "integer_record", "float_record")
FIELDS = ("population trial order provider phase n total_ns p50_ns p95_ns p99_ns max_ns "
          "rss_bytes lua_bytes native_peak_bytes cache_bytes page_loads cache_hits "
          "evictions file_bytes").split()
RUNNER = "build/host/runner"
POOLS = {
    "mbedtls": "build/host/pool-mbedtls/lp_native.so",
    "openssl": "build/host/pool/lp_native.so",
}


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def measure(script, *args):
    lines = subprocess.check_output([RUNNER, script, *map(str, args)], text=True, timeout=180).splitlines()
    assert lines.pop() == "PASS"
    memory = lines.pop().split(",")
    assert memory[0] == "MEM" and len(memory) == 5
    rss, lua = map(int, memory[1:3])
    cache = [-1] * 5
    if lines[-1].startswith("CACHE"):
        label, loads, hits, evictions, peak, reserved = lines.pop().split()
        assert label == "CACHE"
        cache = list(map(int, (peak, reserved, loads, hits, evictions)))
    for line in lines:
        kind, phase, *values = line.split(",")
        n, total, p50, p95, p99, worst = map(int, values)
        assert kind == "TIME" and 0 < p50 <= p95 <= p99 <= worst <= total
        yield [phase, n, total, p50, p95, p99, worst, rss, lua, *cache]


def getmany(out, trials, phases, reference_init, reference_native, candidate_native, paired):
    rng = random.Random(732)
    fixture = out / "bodies"
    fixture.write_bytes(b"".join(
        (rng.randbytes(96).hex()[:96] if i % 4 == 0 else
         ("Meet at station %d, bring the keys. " % i).ljust(96, " ")).encode() for i in range(64)))
    script = "benchmarks/getmany_profile.lua"
    for n in (10000, 100000):
        with tempfile.TemporaryDirectory(dir=out) as folder:
            path, key = Path(folder) / "db", Path(folder) / "key"
            with os.fdopen(os.open(key, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as stream:
                stream.write(os.urandom(32))
            seed = [RUNNER, script, "seed", path, key, str(n), fixture]
            if paired:
                seed.extend(("", POOLS["mbedtls"]))
            assert subprocess.check_output(seed, text=True, timeout=180).strip() == "PASS"
            size = path.stat().st_size
            for trial in range(trials):
                start = trial % len(phases)
                providers = list(POOLS) if paired else ["controlled"]
                if trial % 2:
                    providers.reverse()
                order = 0
                for provider in providers:
                    for phase in phases[start:] + phases[:start]:
                        order += 1
                        args = (path, key, n, fixture)
                        measured = phase
                        if paired:
                            args = (*args, "", POOLS[provider])
                        elif phase == "api_reference":
                            measured = "api"
                            args = (*args, reference_init) if reference_init else (*args, "", reference_native)
                        elif phase == "api" and candidate_native:
                            args = (*args, "", candidate_native)
                        records = list(measure(script, measured, *args))
                        assert len(records) == 1 and records[0][:2] == [measured, 40]
                        records[0][0] = phase
                        assert path.stat().st_size == size
                        yield [n, trial + 1, order, provider, *records[0], size]
                print(n, "trial", trial + 1, flush=True)


def decode(trials):
    for trial in range(trials):
        order = "reverse" if trial % 2 else "forward"
        rows = list(measure("benchmarks/float_decode.lua", order))
        assert tuple(row[0] for row in rows) == (DECODE if order == "forward" else DECODE[::-1])
        for i, row in enumerate(rows, 1):
            yield [0, trial + 1, i, "resident", *row, 0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("getmany", "float"))
    parser.add_argument("--trials", type=int, default=7)
    parser.add_argument("--packed-key-study", action="store_true")
    parser.add_argument("--reference-init", type=Path)
    parser.add_argument("--reference-native", type=Path)
    parser.add_argument("--candidate-native", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    comparisons = (args.packed_key_study, args.reference_init, args.reference_native)
    if args.trials < 1 or (args.mode != "getmany" and any(comparisons)):
        parser.error("use at least one trial; comparison options require getmany")
    if sum(bool(option) for option in comparisons) > 1:
        parser.error("choose one comparison")
    if args.candidate_native and not args.reference_native:
        parser.error("--candidate-native requires --reference-native")
    out = args.output or Path("build/benchmarks/read-profile") / args.mode
    out.mkdir(parents=True, exist_ok=True)
    paired = args.mode == "getmany" and not any(comparisons)
    modules = [RUNNER, "build/host/pool/lp_native.so", "build/host/lp_native.so",
               "benchmarks/read_profile.py", "benchmarks/" +
               ("getmany_profile.lua" if args.mode == "getmany" else "float_decode.lua")]
    if paired:
        modules.append(POOLS["mbedtls"])
    sources = modules + [str(path) for path in sorted(Path("persist").rglob("*.lua"))]
    sources.extend(str(path) for path in
                   (args.reference_init, args.reference_native, args.candidate_native) if path is not None)
    hashes = {path: digest(path) for path in sources}
    phases = ("api", "api_packed_key") if args.packed_key_study else PHASES
    if args.reference_init or args.reference_native:
        phases = ("api_reference", "api")
    if args.mode == "getmany":
        cases = getmany(out, args.trials, phases, args.reference_init, args.reference_native, args.candidate_native, paired)
    else:
        cases = decode(args.trials)
    raw = list(cases)
    assert {path: digest(path) for path in sources} == hashes
    with (out / "trials.csv").open("w") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(FIELDS)
        writer.writerows(raw)
    environment = {"contract": 2, "mode": args.mode, "packed_key_study": args.packed_key_study, "trials": args.trials,
                   "os": platform.platform(), "revision": subprocess.check_output(
                       ["git", "rev-parse", "HEAD"], text=True).strip(),
                   "sources": hashes, "sha256": digest(out / "trials.csv")}
    if args.reference_init:
        environment["reference_init_sha256"] = digest(args.reference_init)
    if args.reference_native:
        environment["reference_native_sha256"] = digest(args.reference_native)
        environment["candidate_native_sha256"] = digest(args.candidate_native or "build/host/pool/lp_native.so")
    if args.mode == "getmany":
        environment["fixture_sha256"] = digest(out / "bodies")
    (out / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")
    for population, provider, phase in dict.fromkeys((r[0], r[3], r[4]) for r in raw):
        cohort = [r for r in raw if (r[0], r[3], r[4]) == (population, provider, phase)]
        stats = [statistics.median(r[FIELDS.index(key)] for r in cohort) for key in
                 ("p50_ns", "p95_ns", "rss_bytes", "lua_bytes", "native_peak_bytes",
                  "page_loads", "cache_hits", "file_bytes")]
        print(population, provider, phase, *stats)
    print("PASS", len(raw), "phase summaries")


if __name__ == "__main__":
    main()
