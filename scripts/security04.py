"""Run the 0.4 security matrix against the current checkout and disposable keys."""
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MBED = Path("build/study/deps/mbedtls")
LZ4 = Path("build/study/deps/lz4/lib")
LABS = [
    ("spec/sdk/security.lua", "PASS encrypted Private point projection and trusted retirement"),
    ("spec/sdk/retire.lua", "PASS trusted idle and reentrant owner retirement"),
    ("spec/ram32/lifetime.lua", "PASS denied requests and purge"),
    ("spec/sdk/bulk-security04.lua", "PASS encrypted Standard bulk and policy matrix"),
]


def build(out, provider):
    def pkg(flag):
        return shlex.split(subprocess.check_output(
            ["pkg-config", flag, "lua", "sqlite3", "openssl", "libzstd"], text=True))
    flags = ["-O2"]
    if os.getenv("LP_STORAGE_SANITIZE") == "1":
        flags = ["-O1", "-g", "-fsanitize=address,undefined", "-fno-omit-frame-pointer"]
    if provider == "mbedtls":
        flags += ["-DLP_TEST_MBEDTLS", '-DMBEDTLS_CONFIG_FILE="lp_mbed_config.h"',
                  "-I" + str(MBED / "include"), "-I" + str(MBED / "library")]
        flags += [str(MBED / "library" / (part + ".c")) for part in
                  ("aes", "gcm", "block_cipher", "platform_util", "constant_time")]
    subprocess.run([os.getenv("CC", "cc"), "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                    "-DLP_FRAMES", "-DLP_HOST_TRANSFORMS", "-DLP_INTERNAL_RAM32",
                    "-DLP_RAM32_HOST_TEST", "-DLZ4_MEMORY_USAGE=12", "-Inative",
                    "-I" + str(LZ4), *pkg("--cflags"), *flags, "spec/sdk/security04-tree.c",
                    "spec/sdk/security04.c", str(LZ4 / "lz4.c"), *pkg("--libs"), "-o", out],
                   check=True)


def run(exe, script, path, expected):
    # A new process, directory and opaque test authority for every case.
    path.mkdir()
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LUA_PATH", "LUA_CPATH"))}
    env.update(LP_TEST_FD="0", UBSAN_OPTIONS="halt_on_error=1",
               LUA_PATH="./?.lua;./?/init.lua", LUA_CPATH="")
    result = subprocess.run([exe, script, path / "store", "lab"], env=env, input=os.urandom(96),
                            stdout=subprocess.PIPE, timeout=180)
    print(result.stdout.decode(), end="", flush=True)
    result.check_returncode()
    if script.endswith("/security.lua") and b"PASS encrypted Private ordered projection and conditional writes" not in result.stdout:
        raise RuntimeError("Missing encrypted Private write coverage")
    if expected.encode() not in result.stdout:
        raise RuntimeError(f"{script} missed required check {expected}")


def main():
    os.chdir(ROOT)
    subprocess.run(["lua", "-E", "spec/sdk/secret.lua"], check=True)
    with tempfile.TemporaryDirectory(prefix="security04-", dir=ROOT / "build") as tmp:
        for provider in ("mbedtls", "openssl"):
            print("Encrypted RAM32 test authority", provider, flush=True)
            exe = Path(tmp) / provider
            build(exe, provider)
            for script, expected in LABS:
                run(exe, script, Path(tmp) / (provider + "-" + Path(script).stem), expected)
    print("PASS bulk security matrix and encrypted Private integration on both providers")


if __name__ == "__main__":
    main()
