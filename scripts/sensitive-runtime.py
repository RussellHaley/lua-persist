#!/usr/bin/env python3
"""Build the optional Sensitive host interface against the test key authority."""
import argparse
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("mode", choices=("check", "sanitize"), nargs="?", default="check")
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
    subprocess.run([
        os.environ.get("CC", "cc"), "-std=gnu11", "-Wall", "-Wextra", "-Werror",
        *flags, "-DLP_SENSITIVE", "-DLP_FRAMES", "-DLP_HOST_TRANSFORMS",
        "-DLP_INTERNAL_RAM32", "-DLP_RAM32_HOST_TEST", "-DLZ4_MEMORY_USAGE=12",
        "-I" + str(out), "-Inative", "-I" + str(lz4),
        *lua_flags, *pkg("--cflags", *packages),
        "spec/sdk/sensitive-runtime.c", "native/sensitive.c", "native/tree.c", str(lz4 / "lz4.c"),
        *lua_sources, *pkg("--libs", *packages), *lua_libs,
        "-o", str(out / "runtime"),
    ], check=True)
    subprocess.run([out / "runtime", out / "sensitive.lpt"],
                   env=dict(os.environ, UBSAN_OPTIONS="halt_on_error=1"), check=True)
