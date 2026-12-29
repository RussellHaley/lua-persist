#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source platform/host/env.sh
out=build/host
mkdir -p "$out/pool" "$out/pool-mbedtls" "$out/regression"
pin() {
    local path=$1 project=$2 revision=$3
    if [[ ! -d "$path/.git" ]]; then
        git init -q "$path"
    fi
    if ! git -C "$path" cat-file -e "$revision^{commit}" 2>/dev/null; then
        git -C "$path" fetch --depth=1 "https://github.com/$project.git" "$revision"
    fi
    if ! git -C "$path" rev-parse --verify HEAD >/dev/null 2>&1; then
        git -C "$path" checkout -q --detach "$revision"
    fi
    test "$(git -C "$path" rev-parse HEAD)" = "$revision"
    git -C "$path" diff --exit-code --quiet HEAD
}
pin build/lmdb LMDB/lmdb 3a29a24777c82a0165de813ae696a5068b5add30
pin build/study/deps/lz4 lz4/lz4 e77959bd33ba139156219bbe939206564062a5b3
pin build/study/deps/mbedtls Mbed-TLS/mbedtls 82e69999f91126589a28b70dd75b69fbcabe2711
lm=build/lmdb/libraries/liblmdb
lz=build/study/deps/lz4/lib
w=benchmarks/workloads
cc="${CC:-cc}"
read -r -a inc <<<"$(pkg-config --cflags lua sqlite3 openssl libzstd)"
read -r -a libs <<<"$(pkg-config --libs sqlite3 openssl libzstd)"
read -r -a lua <<<"$(pkg-config --libs lua)"
flags=(-O2 -fPIC -Wall -Wextra -Werror "${inc[@]}" -I"$lz" -DLZ4_MEMORY_USAGE=12)
shared=(-shared)
if [[ $(uname) == Darwin ]]; then shared=(-bundle -undefined dynamic_lookup); fi
"$cc" "${flags[@]}" "$w/raw.c" "${libs[@]}" -o "$out/raw"
"$cc" "${flags[@]}" "${shared[@]}" -DLUA_BINDING "$w/raw.c" "${libs[@]}" -o "$out/direct.so"
"$cc" "${flags[@]}" "$w/runner.c" "${lua[@]}" -o "$out/runner"
"$cc" "${flags[@]}" -c "$lz/lz4.c" -o "$out/lz4.o"
native=(native/tree.c platform/host/binding.c "${libs[@]}")
"$cc" "${flags[@]}" "${shared[@]}" "${native[@]}" -o "$out/regression/lp_native.so"
"$cc" "${flags[@]}" -DLP_NATIVE -DLP_CRASH_TEST -DLP_FRAMES -DLP_HOST_TRANSFORMS \
    spec/runner.c "$out/lz4.o" "${native[@]}" "${lua[@]}" -o build/crash-runner
"$cc" "${flags[@]}" -DLP_NATIVE -DLP_CRASH_TEST -DLP_FRAMES -DLP_HOST_TRANSFORMS \
    -DLP_INTERNAL_RAM32 -DLP_RAM32_HOST_TEST spec/runner.c "$out/lz4.o" "${native[@]}" "${lua[@]}" -o "$out/crash-pool"
for mode in regular pool; do
    dest=$out
    extra=(-DLP_FRAMES -DLP_HOST_TRANSFORMS)
    if [[ $mode == pool ]]; then dest=$out/pool; extra+=(-DLP_INTERNAL_RAM32 -DLP_RAM32_HOST_TEST); fi
    "$cc" "${flags[@]}" "${shared[@]}" "${extra[@]}" "$out/lz4.o" "${native[@]}" -o "$dest/lp_native.so"
done
# Same pooled LPS3 build and host entropy source, with Mbed TLS providing GCM.
# Keep the OpenSSL module available for matched runs and interoperability checks.
mbed=build/study/deps/mbedtls
mbedflags=(-DLP_HOST_MBED '-DMBEDTLS_CONFIG_FILE="lp_mbed_config.h"' -Inative -I"$mbed/include" -I"$mbed/library")
mbedsrc=()
for src in aes gcm block_cipher platform_util constant_time; do mbedsrc+=("$mbed/library/$src.c"); done
build_mbed() {
    local dest=$1
    shift
    mkdir -p "$dest"
    "$cc" "${flags[@]}" "${shared[@]}" -DLP_FRAMES -DLP_HOST_TRANSFORMS \
        -DLP_INTERNAL_RAM32 -DLP_RAM32_HOST_TEST "${mbedflags[@]}" \
        "$@" "$out/lz4.o" native/tree.c platform/host/binding.c "${mbedsrc[@]}" "${libs[@]}" \
        -o "$dest/lp_native.so"
}
if [[ $(uname) == Darwin && $(uname -m) == arm64 ]] &&
    [[ $(sysctl -n hw.optional.arm.FEAT_AES 2>/dev/null) == 1 &&
       $(sysctl -n hw.optional.arm.FEAT_PMULL 2>/dev/null) == 1 ]]; then
    build_mbed "$out/pool-mbedtls-software"
    build_mbed "$out/pool-mbedtls-arm" -DMBEDTLS_AESCE_C "$mbed/library/aesce.c"
    cp "$out/pool-mbedtls-arm/lp_native.so" "$out/pool-mbedtls/lp_native.so"
else
    build_mbed "$out/pool-mbedtls"
fi
"$cc" "${flags[@]}" -I"$lm" -c native/lp_lmdb.c -o "$out/lmdb.o"
sed '/check(L,mdb_env_create/a\
    check(L,mdb_env_set_mapsize(e->env,256u*1024*1024));
' native/lp_lmdb.c >"$out/large.c"
grep -q '256u\*1024' "$out/large.c"
"$cc" "${flags[@]}" -I"$lm" -c "$out/large.c" -o "$out/large.o"
for src in mdb midl; do "$cc" -O2 -fPIC -c "$lm/$src.c" -o "$out/$src.o"; done
for kind in lmdb large; do
    dest=$out
    if [[ $kind == lmdb ]]; then dest=$out/regression; fi
    "$cc" "${shared[@]}" "$out/$kind.o" "$out/mdb.o" "$out/midl.o" -pthread -o "$dest/lp_lmdb.so"
done
