"""Build an isolated Lua delivery tree from the SDK's rockspec inventory."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
from sensitive_bundle import MODULES

ROOT = Path(__file__).resolve().parents[1]
OFFLINE = {
    "persist.migrate", "persist.upgrade", "persist.generation",
    "persist.maintenance", "persist.index_rebuild", "persist.index", "persist.rebuild",
}
EXTERNAL = {"persist.providers.memory", "persist.providers.lmdb"}


def inventory(root):
    text = (root / "lua-persist-scm-1.rockspec").read_text(encoding="utf-8")
    section = text.split("modules = {", 1)[1].split("}", 1)[0]
    entries = re.findall(r'\["([^"]+)"\]\s*=\s*"([^"]+)"', section)
    if not entries or len(dict(entries)) != len(entries):
        raise ValueError("Invalid rockspec module inventory")
    result = dict(entries)
    for name, path in result.items():
        expected = "persist/init.lua" if name == "persist" else name.replace(".", "/") + ".lua"
        if path != expected or not (root / path).resolve().is_relative_to(root.resolve()):
            raise ValueError(f"Invalid module path: {name}")
        if not (root / path).is_file():
            raise ValueError(f"Missing module: {name}")
    return result


def select(root, profile):
    all_modules = inventory(root)
    if profile == "full":
        return all_modules
    if profile == "sensitive":
        selected = dict(MODULES)
        if any(all_modules.get(k) != v for k, v in selected.items()):
            raise ValueError("Sensitive inventory differs from rockspec")
        return selected
    excluded = EXTERNAL | {"persist.tuner"}
    if profile == "runtime":
        excluded |= OFFLINE
    return {k: v for k, v in all_modules.items() if k not in excluded}


def build(root, output, profile, luac=None):
    modules = select(root, profile)
    # Never merge with or overwrite a pre-existing delivery.
    output.mkdir(parents=False, exist_ok=False)
    try:
        files = []
        for name, path in sorted(modules.items()):
            src, dst = root / path, output / path
            dst.parent.mkdir(parents=True, exist_ok=True)
            if luac:
                subprocess.run([luac, "-s", "-o", str(dst), str(src)], check=True)
            else:
                shutil.copyfile(src, dst)
            data = dst.read_bytes()
            files.append({"module": name, "path": path, "source_bytes": src.stat().st_size,
                          "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()})
        manifest = {"profile": profile, "format": "stripped-bytecode" if luac else "source",
                    "source_bytes": sum(f["source_bytes"] for f in files),
                    "bytes": sum(f["bytes"] for f in files), "modules": files}
        (output / "inventory.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        return manifest
    except BaseException:
        # Only the new directory created by this invocation is removed.
        shutil.rmtree(output)
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=("full", "runtime", "maintenance", "sensitive"), required=True)
    parser.add_argument("--output", type=Path, required=True, help="New directory; parent must exist")
    parser.add_argument("--luac", help="Opt in to stripped bytecode using this target-compatible luac")
    args = parser.parse_args()
    try:
        manifest = build(ROOT, args.output.resolve(), args.profile, args.luac)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"package07: {error}\n")
    print(f'{manifest["profile"]}: {len(manifest["modules"])} modules, {manifest["bytes"]} bytes')


if __name__ == "__main__":
    main()
