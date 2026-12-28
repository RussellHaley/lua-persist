"""Compile and run fixed-media NOR accounting in a disposable directory."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--sectors", action="store_true", help="include per-sector counters")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / "flash04"
        subprocess.run([os.environ.get("CC", "cc"), "-O2", "-Wall", "-Wextra", "-Werror",
                        "-Inative", "benchmarks/flash04.c", "native/tree.c", "-o", str(exe)],
                       cwd=ROOT, check=True)
        subprocess.run([str(exe), *(["--sectors"] if args.sectors else [])], cwd=ROOT, check=True)


if __name__ == "__main__":
    main()
