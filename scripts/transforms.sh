#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
openssl=${OPENSSL_ROOT:-$(brew --prefix openssl@3)}
zstd=${ZSTD_ROOT:-$(brew --prefix zstd)}
lz=build/study/deps/lz4/lib
mkdir -p build/study
common=(-I"$openssl/include" -I"$zstd/include" -I"$lz" -I"$phone/third_party/sqlite" -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLZ4_MEMORY_USAGE=12)
libs=(-L"$openssl/lib" -L"$zstd/lib" -lcrypto -lzstd build/sql-kv.o build/sql-vfs.o)
dest=build/study/lp_native.so
if [ "${1:-}" = trace ]; then
    common+=(-DLP_WRITE_TRACE)
    mkdir -p build/seven/trace
    dest=build/seven/trace/lp_native.so
fi
flags=(-shared -fPIC)
if [[ $(uname) == Darwin ]]; then flags=(-bundle -undefined dynamic_lookup); fi
if [ "${1:-}" = sanitize ]; then
    src=$phone/third_party/lua
    cc -g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer "${common[@]}" -I"$src" -DLP_NATIVE -DLP_CRASH_TEST spec/runner.c native/{tree,lp_native}.c "$lz/lz4.c" build/lp-lua.o "${libs[@]}" -o build/study/runner
else
    cc -O2 -fPIC "${common[@]}" -c "$lz/lz4.c" -o build/study/lz4.o
    cc -O2 -Wall -Wextra -Werror "${common[@]}" -I"$(pkg-config --variable=includedir lua)" "${flags[@]}" native/{tree,lp_native}.c build/study/lz4.o "${libs[@]}" -o "$dest"
fi
