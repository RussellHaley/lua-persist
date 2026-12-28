#!/usr/bin/env python3
"""Build and run the shared crypto workload in an isolated handset simulator copy.

Requires macOS, the prepared handset build/ce-handset, GNU make and pexpect.
The source handset checkout is never built or edited. Each trial uses a new
hostfs directory and a synthetic key. The copied build is retained for inspection.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

SDK = Path(__file__).resolve().parents[1]
DEFAULT_PHONE = Path.home() / "feature-phone/software"
WOLFSSL_REVISION = "4fbd4fd36a21efd9d1a7e17aba390e91c78693b1"

# Inserted into the *copied* handset.c so the benchmark uses its real frame and
# valid functions, including its Darwin entropy and mbedTLS GCM implementation.
BENCH_C = r"""
extern uint64_t host_gettime(bool rtc);
static int bench_clock(lua_State *L)
{
    lua_pushinteger(L,(lua_Integer)(host_gettime(false) & 0x7fffffff));
    return 1;
}
static int bench_sample(lua_State *L)
{
    sample(luaL_checkstring(L,1));
    return 0;
}
static int crypto_bench(int argc,char **argv)
{
    if (argc!=4 && argc!=5) return 2;
    bool wolf=argc==5 && !strcmp(argv[4],"wolfcrypt");
    if (argc==5 && !wolf && strcmp(argv[4],"mbedtls")) return 2;
#ifndef BENCH_WOLFCRYPT
    if (wolf) return 2;
#endif
    char *end=NULL;
    long rows=strtol(argv[2],&end,10);
    if (!end || *end || rows<1000 || rows>100000 || rows%25) return 2;
    long trial=strtol(argv[3],&end,10);
    if (!end || *end || trial<1) return 2;
    unsigned char secret[32],extra;
    int fd=open("/data/test.key",O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
    struct stat st;
    bool ok=fd>=0 && !fstat(fd,&st) && S_ISREG(st.st_mode) &&
        st.st_size==sizeof secret && read(fd,secret,sizeof secret)==sizeof secret &&
        read(fd,&extra,1)==0;
    if (fd>=0 && close(fd)) ok=false;
    int rc;
#ifdef BENCH_WOLFCRYPT
    if (wolf) {
        rc=ok ? bench_crypto_init(secret) : -1;
    } else
#endif
    {
        mbedtls_gcm_init(&cipher);
        cipher_live=true;
        rc=ok ? mbedtls_gcm_setkey(&cipher,MBEDTLS_CIPHER_ID_AES,secret,256) : -1;
    }
    explicit_bzero(secret,sizeof secret);
    atomic_store(&locked,false);
    lua_State *L=NULL;
    int status=1;
    if (rc) goto done;
    L=luaL_newstate();
    if (!L) goto done;
    luaL_openlibs(L);
    luaL_requiref(L,"lp_native",luaopen_lp_native,0);
    lua_pop(L,1);
    LPKeyRef ref={.context=&cipher,.device=1,.profile=1,.generation=1,.epoch=1,.valid=valid,.frame=frame};
    size_t provider_bytes=sizeof cipher;
#ifdef BENCH_WOLFCRYPT
    if (wolf) {
        ref.context=bench_crypto_context();
        ref.valid=wolf_valid;
        ref.frame=wolf_frame;
        provider_bytes=sizeof bench_cipher;
    }
#endif
    printf("PROVIDER %s context=%zu\n",wolf ? "wolfcrypt" : "mbedtls",provider_bytes);
    lp_push_key(L,&ref);
    lua_setglobal(L,"crypto_keyref");
    lua_pushcfunction(L,bench_clock); lua_setglobal(L,"clock_ns");
    lua_pushcfunction(L,bench_sample); lua_setglobal(L,"bench_sample");
    lua_getglobal(L,"package");
    lua_pushliteral(L,"/data/?.lua;/data/?/init.lua");
    lua_setfield(L,-2,"path"); lua_pop(L,1);
    lua_createtable(L,4,0);
    lua_pushstring(L,wolf ? "nuttx-wolfcrypt" : "nuttx-mbedtls"); lua_rawseti(L,-2,1);
    lua_pushliteral(L,"/data/bench.lpt"); lua_rawseti(L,-2,2);
    lua_pushinteger(L,rows); lua_rawseti(L,-2,3);
    lua_pushinteger(L,trial); lua_rawseti(L,-2,4);
    lua_setglobal(L,"arg");
    sample("bench-start");
    rc=luaL_loadfile(L,"/data/crypto_workload.lua");
    if (!rc) rc=lua_pcall(L,0,0,0);
    if (rc) printf("BENCH_ERROR %s\n",lua_tostring(L,-1) ?: "unknown");
    else status=0;
done:
    if (L) lua_close(L);
    atomic_store(&locked,true);
#ifdef BENCH_WOLFCRYPT
    if (wolf) {
        bench_crypto_free();
    } else
#endif
    {
        mbedtls_gcm_free(&cipher);
        cipher_live=false;
    }
    sample("bench-closed");
    printf("%s crypto-bench\n",status ? "FAIL" : "PASS");
    return status;
}
"""


def bench_source(handset):
    # Compile the exact handset validity, GCM and stack/heap sampling functions.
    begin = handset.index("static int valid(const LPKeyRef *ref)")
    end = handset.index("static int services(lua_State *L)", begin)
    return ("""
#include <nuttx/config.h>
#include <nuttx/arch.h>
#include <nuttx/sched.h>
#include <malloc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <stdatomic.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include <mbedtls/gcm.h>
#include "tree.h"
#include "host_crypto.h"
int luaopen_lp_native(lua_State *);
unsigned long lp_sql_bytes,lp_sql_syncs;
static atomic_bool locked;
static mbedtls_gcm_context cipher;
static bool cipher_live;
""" + handset[begin:end] + """
#ifdef BENCH_WOLFCRYPT
#define valid wolf_valid
#define frame wolf_frame
#include "wolfcrypt_provider.c"
#undef frame
#undef valid
#endif
""" + BENCH_C + """
int main(int argc,char **argv)
{
    return argc>1 && !strcmp(argv[1],"lp-bench") ? crypto_bench(argc,argv) : 2;
}
""")


BENCH_MAKE = r"""include $(APPDIR)/Make.defs
PROGNAME = handset
PRIORITY = 100
STACKSIZE = 131072
MODULE = $(CONFIG_HANDSET_SIM)
MAINSRC = handset.c
CSRCS = sqlite3.c phone_vfs.c tree.c lp_native.c
CSRCS += lz4.c aes.c gcm.c block_cipher.c platform_util.c constant_time.c
CFLAGS += -I$(APPDIR)/handset -I$(APPDIR)/interpreters/lua/lua -DPHONE_SQLITE_LEAN=1
CFLAGS += -DSQLITE_CUSTOM_INCLUDE=phone_sqlite_config.h -Os -U__OPTIMIZE__
CFLAGS += -DLP_FRAMES -DLP_MBED_SIM -DLZ4_MEMORY_USAGE=12 -I$(APPDIR)/handset/include -I$(APPDIR)/handset/library
CFLAGS += -DMBEDTLS_CONFIG_FILE=\"handset_mbed.h\"
include $(APPDIR)/Application.mk
"""


def clone_stage(source, stage):
    # APFS copy-on-write where available. Fall back to a normal independent copy.
    if sys.platform == "darwin":
        result = subprocess.run(["cp", "-cR", str(source), str(stage)], check=False)
        if result.returncode == 0:
            return
        if stage.exists():
            shutil.rmtree(stage)
    shutil.copytree(source, stage, symlinks=True)


def prepare(phone, cache, wolfssl=None):
    source = phone / "build/ce-handset"
    if not (source / "nuttx/.config").is_file():
        raise RuntimeError(f"Prepared handset build missing at {source}")
    cache.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix="crypto-nuttx-", dir=cache))
    stage.rmdir()
    print(f"Cloning prepared simulator to {stage}", flush=True)
    clone_stage(source, stage)

    # Rewrite absolute links into the old build. Other links refer to read-only
    # source inputs. Never write through them when installing our changes.
    for base, dirs, files in os.walk(stage, followlinks=False):
        for name in dirs + files:
            path = Path(base) / name
            if path.is_symlink():
                target = os.readlink(path)
                if target == str(source) or target.startswith(str(source) + "/"):
                    path.unlink()
                    path.symlink_to(str(stage) + target[len(str(source)):])

    app = stage / "apps/handset"
    def install(path, data):
        # Unlink first even for a symlink to a source file.
        if path.exists() or path.is_symlink():
            path.unlink()
        path.write_bytes(data)

    original = (phone / "simulator/nuttx/handset.c").read_text()
    install(app / "handset.c", bench_source(original).encode())
    makefile = BENCH_MAKE
    if wolfssl:
        wolf_revision = subprocess.check_output(
            ["git", "-C", str(wolfssl), "rev-parse", "HEAD"], text=True).strip()
        if wolf_revision != WOLFSSL_REVISION:
            raise RuntimeError("WolfSSL must match the isolated NuttX 5.5.4 benchmark pin")
        dirty = subprocess.check_output(
            ["git", "-C", str(wolfssl), "status", "--porcelain"], text=True).strip()
        if dirty:
            raise RuntimeError("WolfSSL input checkout must be clean")
        wolf_stage = app / "wolfssl-src"
        shutil.copytree(wolfssl / "wolfssl", wolf_stage / "wolfssl")
        (wolf_stage / "wolfcrypt/src").mkdir(parents=True)
        for name in ("aes.c", "misc.c"):
            shutil.copy2(wolfssl / "wolfcrypt/src" / name, wolf_stage / "wolfcrypt/src" / name)
        install(app / "user_settings.h", (SDK / "benchmarks/wolfcrypt_settings.h").read_bytes())
        install(app / "wolfcrypt_provider.c", (SDK / "benchmarks/wolfcrypt_provider.c").read_bytes())
        wolf_make = """CSRCS += wolfssl-src/wolfcrypt/src/aes.c
CFLAGS += -DBENCH_WOLFCRYPT -DWOLFSSL_USER_SETTINGS -I$(APPDIR)/handset/wolfssl-src
"""
        makefile = makefile.replace("include $(APPDIR)/Application.mk", wolf_make + "include $(APPDIR)/Application.mk")
        install(stage / "wolfssl-revision", (wolf_revision + "\n").encode())
    install(app / "Makefile", makefile.encode())
    # The current SDK's native tree and Lua binding replace the baseline SDK.
    for name in ("tree.c", "tree.h", "lp_native.c", "storage.h"):
        install(app / name, (SDK / "native" / name).read_bytes())
    for path in (SDK / "native").glob("*.inc"):
        install(app / path.name, path.read_bytes())

    config = stage / "nuttx/.config"
    config_text = config.read_text().replace(str(source), str(stage))
    if "CONFIG_FS_LARGEFILE=y" not in config_text:
        config_text = config_text.replace("# CONFIG_FS_LARGEFILE is not set", "CONFIG_FS_LARGEFILE=y")
    install(config, config_text.encode())
    generated = stage / "nuttx/include/nuttx/config.h"
    if generated.is_file() and not generated.is_symlink():
        install(generated, generated.read_text().replace(str(source), str(stage)).encode())

    # Generated dependency/object names contain the original absolute build
    # directory. Rebuild them in the clone, without invoking clean on source links.
    for base, _, files in os.walk(stage, followlinks=False):
        for name in files:
            path = Path(base) / name
            if path.is_symlink():
                continue
            if name.endswith((".o", ".a")) or name in ("Make.dep", ".built", ".depend"):
                path.unlink()
    print(f"Building isolated simulator at {stage}", flush=True)
    make = ["gmake", "-C", str(stage / "nuttx")]
    subprocess.run([*make, "olddefconfig"], check=True)
    subprocess.run([*make, f"-j{os.environ.get('JOBS', '8')}"], check=True)
    return stage


def run_trial(stage, rows, trial, provider=None):
    import pexpect
    with tempfile.TemporaryDirectory(prefix="crypto-nuttx-profile-") as temporary:
        profile = Path(temporary)
        shutil.copytree(SDK / "persist", profile / "persist")
        shutil.copyfile(SDK / "benchmarks/crypto_workload.lua", profile / "crypto_workload.lua")
        fd = os.open(profile / "test.key", os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as stream:
            stream.write(os.urandom(32))
        print(f"Running NuttX rows={rows} trial={trial} provider={provider or 'mbedtls'}", flush=True)
        with pexpect.spawn(str(stage / "nuttx/nuttx"), cwd=str(profile),
                           encoding="utf8", timeout=1800, maxread=65536) as child:
            child.expect_exact("nsh> ")
            options = f" {provider}" if provider else ""
            child.sendline(f"handset lp-bench {rows} {trial}{options}")
            child.expect_exact("nsh> ")
            output = child.before.replace("\r", "")
            print(output, flush=True)
            child.sendline("poweroff")
            child.expect(pexpect.EOF)
        if "PASS crypto-bench" not in output or "BENCH_ERROR" in output:
            raise RuntimeError("NuttX crypto workload failed")
        times = [line.split(",") for line in output.splitlines() if line.startswith("TIME,")]
        resources = [line.split(",") for line in output.splitlines() if line.startswith("RESOURCE,")]
        ram = []
        for line in output.splitlines():
            match = re.fullmatch(r"RAM (\S+) used=(\d+) peak=(\d+) free=(\d+) largest=(\d+) arena=(\d+) stack=(\d+)/(\d+)", line)
            if match:
                phase, *values = match.groups()
                ram.append(dict(phase=phase, **dict(zip(
                    ("used", "peak", "free", "largest", "arena", "stack_used", "stack_reserved"),
                    map(int, values)))))
        expected = {"seed25", "get", "latest20", "many100", "create1", "update1", "delete1"}
        if (len(times) != len(expected) or {row[1] for row in times} != expected
                or not resources or not ram):
            raise RuntimeError("Incomplete benchmark records")
        context = re.search(r"^PROVIDER (mbedtls|wolfcrypt) context=(\d+)$", output, re.MULTILINE)
        if provider and (not context or context[1] != provider):
            raise RuntimeError("Simulator did not use the requested provider")
        return dict(rows=rows, trial=trial, provider=provider or "mbedtls",
                    provider_context_bytes=int(context[2]) if context else None, raw=output, times=times,
                    resources=resources, ram=ram, final_file_bytes=(profile / "bench.lpt").stat().st_size)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--phone", type=Path, default=DEFAULT_PHONE)
    parser.add_argument("--cache", type=Path, default=SDK / "build/crypto-nuttx")
    parser.add_argument("--rows", type=int, nargs="+", default=[1000])
    parser.add_argument("--trials", type=int, default=3)
    parser.add_argument("--prepare-only", action="store_true", help="Clone and build without booting")
    parser.add_argument("--stage", type=Path, help="Reuse a previously built isolated simulator")
    parser.add_argument("--report", type=Path, help="Write a new JSON report")
    parser.add_argument("--wolfssl", type=Path, help="Pin-matched WolfSSL source for a dual-provider build")
    parser.add_argument("--compare-wolfcrypt", action="store_true", help="Alternate both providers in a dual-provider build")
    args = parser.parse_args()
    if any(n < 1000 or n > 100000 or n % 25 for n in args.rows) or args.trials < 1:
        parser.error("Rows must be 1000..100000 in multiples of 25 and trials must be positive")
    phone, cache = args.phone.resolve(), args.cache.resolve()
    if cache == phone or phone in cache.parents:
        parser.error("Cache must be outside the handset source checkout")
    if args.stage:
        stage = args.stage.resolve()
        if cache not in stage.parents or not (stage / "nuttx/nuttx").is_file():
            parser.error("--stage must be a built simulator under --cache")
    else:
        stage = prepare(phone, cache, args.wolfssl.resolve() if args.wolfssl else None)
    if args.compare_wolfcrypt and not (stage / "wolfssl-revision").is_file():
        parser.error("--compare-wolfcrypt requires a stage built with --wolfssl")
    print(f"Built simulator {stage / 'nuttx/nuttx'}", flush=True)
    if not args.prepare_only:
        records = []
        for rows in args.rows:
            for trial in range(1, args.trials + 1):
                if args.compare_wolfcrypt:
                    providers = ("mbedtls", "wolfcrypt") if trial % 2 else ("wolfcrypt", "mbedtls")
                    for position, provider in enumerate(providers, 1):
                        result = run_trial(stage, rows, trial, provider)
                        result["position"] = position
                        records.append(result)
                else:
                    records.append(run_trial(stage, rows, trial))
        if args.report:
            sources = [Path(__file__).resolve(), SDK / "benchmarks/crypto_workload.lua",
                       stage / "nuttx/nuttx", stage / "apps/handset/handset.c",
                       stage / "apps/handset/tree.c", stage / "apps/handset/lp_native.c"]
            if args.compare_wolfcrypt:
                sources.extend([stage / "apps/handset/wolfcrypt_provider.c",
                                stage / "apps/handset/user_settings.h",
                                stage / "apps/handset/wolfssl-src/wolfcrypt/src/aes.c"])
            report = dict(contract="crypto-lps3-v1", utc=datetime.now(timezone.utc).isoformat(),
                          stage=str(stage), provider="nuttx-paired" if args.compare_wolfcrypt else "nuttx-mbedtls",
                          wolfssl_revision=(stage / "wolfssl-revision").read_text().strip()
                              if args.compare_wolfcrypt else None,
                          records=records,
                          sha256={str(path): digest(path) for path in sources})
            with args.report.open("x") as stream:
                json.dump(report, stream, indent=2)
                stream.write("\n")
            print(f"Report written to {args.report}", flush=True)


if __name__ == "__main__":
    main()
