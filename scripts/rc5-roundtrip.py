"""Verify shared RC5, 0.4, 0.5, 0.6 and 0.7 store formats after `make host`.

RC5 cannot resume 0.4 bulk jobs or run streamed reaction rules. The fixture
uses the legacy reaction journal and keeps bulk edits atomic.
"""

import os
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
CURRENT_TAG = "v0.7.0-beta.1"
HISTORICAL_TAGS = ("v0.3.0rc5", "v0.4.0", "v0.5.0", "v0.6.0")
DEPENDENCIES = ("build/lmdb", "build/study/deps/lz4", "build/study/deps/mbedtls")
PROFILES = tuple((provider, "regression") for provider in ("file", "tree", "mapped", "sqlite", "lmdb")) + (
    ("tree", "pool"),
    ("tree", "pool-mbedtls"),
)


def build_historical(work, tag, env):
    archive = work / f"{tag}.tar"
    source = work / tag
    source.mkdir()
    revision = subprocess.check_output(
        ["git", "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}"], cwd=ROOT, env=env, text=True
    ).strip()
    print(f"Building {tag} ({revision}) with cached host dependencies", flush=True)
    subprocess.run(["git", "archive", "-o", archive, revision], cwd=ROOT, env=env, check=True)
    subprocess.run(["tar", "-xf", archive], cwd=source, env=env, check=True)
    for path in DEPENDENCIES:
        dest = source / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["git", "-c", "advice.detachedHead=false", "clone", "--quiet", "--no-local", ROOT / path, dest],
            cwd=source, env=env, check=True,
        )
    subprocess.run(["bash", "platform/host/build.sh"], cwd=source, env=env, check=True)
    return source


def roundtrip(work, historical, tag, key, provider, module_dir, layout, first, env):
    second = CURRENT_TAG if first == tag else tag
    versions = {tag: historical, CURRENT_TAG: ROOT}
    storage = {"regression": provider, "pool": "tree LZ4 OpenSSL", "pool-mbedtls": "tree LZ4 Mbed TLS"}
    label = f"{storage[module_dir]} ({layout}) {first} -> {second} -> {first}"
    path = work / f"{tag}-{provider}-{module_dir}-{layout}-{first}"
    for phase, version in (("seed", first), ("mutate", second), ("verify", first), ("confirm", second)):
        source = versions[version]
        isolated = dict(env, LUA_PATH=f"{source}/?.lua;{source}/?/init.lua",
                        LUA_CPATH=f"{source}/build/host/{module_dir}/?.so")
        result = subprocess.run(
            ["lua", ROOT / "spec/sdk/rc5-roundtrip.lua", version, phase, provider, layout, path,
             *([key] if module_dir != "regression" else [])],
            cwd=source, env=isolated,
        )
        if result.returncode:
            raise SystemExit(f"FAIL {label} {phase} ({version}), Lua exit {result.returncode}")
    print(f"PASS {label}", flush=True)


def main():
    host = ROOT / "build/host"
    for module in ("regression/lp_lmdb.so", "regression/lp_native.so", "pool/lp_native.so",
                   "pool-mbedtls/lp_native.so"):
        if not (host / module).is_file():
            raise SystemExit(f"Missing {host / module}. Build the current host modules with make host.")
    for path in DEPENDENCIES:
        if not (ROOT / path / ".git").is_dir():
            raise SystemExit(f"Missing cached dependency {path}. Prepare the host build first.")

    env = {k: v for k, v in os.environ.items() if not k.startswith(("LUA_INIT", "LUA_PATH", "LUA_CPATH"))}
    env["GIT_ALLOW_PROTOCOL"] = "file"
    base = ROOT / "build/rc5-roundtrip"
    base.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=base) as tmp:
        work = Path(tmp)
        key = work / "key"
        fd = os.open(key, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(os.urandom(32))
        for tag in HISTORICAL_TAGS:
            historical = build_historical(work, tag, env)
            for provider, module_dir in PROFILES:
                for layout in ("classic", "binary"):
                    for first in (tag, CURRENT_TAG):
                        roundtrip(work, historical, tag, key, provider, module_dir, layout, first, env)


if __name__ == "__main__":
    main()
