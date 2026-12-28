"""Million-row LPS3 capacity check, one fresh process per crypto provider."""
import os
from pathlib import Path
import random
import subprocess
import tempfile

from run import check, counts


def run(out, engine, provider, fixture):
    with tempfile.TemporaryDirectory(dir=out) as directory:
        folder = Path(directory)
        key, db = folder / "key", folder / "store"
        with os.fdopen(os.open(key, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as stream:
            stream.write(os.urandom(32))
        cmd = ["build/host/runner", "benchmarks/workloads/bulk.lua", engine, db, "million", key, fixture]
        log = subprocess.check_output(cmd, text=True, timeout=1800).splitlines()
        ops = counts("million")
        check(len(log) == len(ops) + 3, "missing phase")
        log[-3] = log[-3].replace("\t", ",")
        check(log[-1] == "PASS" and log[-2].startswith("MEM,") and log[-3].startswith("TREE,"), log[-3:])
        for line, (op, n) in zip(log, ops.items()):
            check(line.split(",")[:3] == ["TIME", op, str(n)], line)
        log.append("FILE," + str(db.stat().st_size))
        (out / f"million-{provider}.log").write_text("\n".join(log) + "\n")
        print(f"Provider {provider}", *log, sep="\n", flush=True)


def main():
    out = Path("build/benchmarks/scale")
    out.mkdir(exist_ok=True, parents=True)
    rng = random.Random(732)
    fixture = out / "bodies"
    fixture.write_bytes(b"".join(
        (rng.randbytes(96).hex()[:96] if i % 4 == 0 else
         ("Meet at station %d, bring the keys. " % i).ljust(96, " ")).encode() for i in range(64)))
    for engine, provider in (("mbedtls", "mbedtls"), ("aes", "openssl")):
        run(out, engine, provider, fixture)


if __name__ == "__main__":
    main()
