"""Report module and host binary sizes using the same luac for both revisions."""
import argparse
import csv
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def command(*args):
    return subprocess.check_output(args, cwd=ROOT)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline", default="v0.3.0rc5")
    parser.add_argument("--baseline-host", default="build/bulk-baseline/host")
    parser.add_argument("--host", default="build/host")
    args = parser.parse_args()
    luac = os.environ.get("LUAC", "luac")
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["revision", "kind", "name", "file_bytes", "stripped_lua_bytes",
                     "text", "data", "bss"])
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        compiled = tmp / "module.luac"
        source = tmp / "module.lua"
        paths = command("git", "ls-tree", "-r", "--name-only", args.baseline, "--", "persist").decode().splitlines()
        for rev, files in [(args.baseline, paths),
                           ("working", sorted(str(p.relative_to(ROOT)) for p in (ROOT / "persist").rglob("*.lua")))]:
            total_source = total_stripped = 0
            for name in files:
                if not name.endswith(".lua"):
                    continue
                raw = command("git", "show", f"{args.baseline}:{name}") if rev == args.baseline else (ROOT / name).read_bytes()
                source.write_bytes(raw)
                subprocess.run([luac, "-s", "-o", str(compiled), str(source)], check=True)
                size = compiled.stat().st_size
                writer.writerow([rev, "lua", name, len(raw), size, "", "", ""])
                total_source += len(raw)
                total_stripped += size
            writer.writerow([rev, "lua-total", "persist", total_source, total_stripped, "", "", ""])
        for rev, folder in [(args.baseline, args.baseline_host), ("working", args.host)]:
            base = ROOT / folder
            if not base.is_dir():
                print(f"Missing host binaries: {base}", file=sys.stderr)
                continue
            for path in sorted(base.rglob("*.so")):
                # Ignore unrelated test binaries in build subdirectories.
                rel = path.relative_to(base)
                if len(rel.parts) > 2 or (len(rel.parts) == 2 and not rel.parts[0].startswith("pool")):
                    continue
                lines = command("size", str(path)).decode().splitlines()
                fields = lines[-1].split()
                if len(fields) < 4:
                    raise ValueError(f"Unrecognized size output for {path}")
                text, data, bss = map(int, fields[:3])
                writer.writerow([rev, "native", str(rel), path.stat().st_size, "", text, data, bss])


if __name__ == "__main__":
    main()
