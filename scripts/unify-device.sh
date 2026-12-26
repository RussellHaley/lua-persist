#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d build/unify/legacy.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
umask 077
head -c32 /dev/urandom >"$tmp/key"
ssl=$(brew --prefix openssl@3)
zstd=$(brew --prefix zstd)
lz=build/study/deps/lz4/lib
for src in build/unify/base/native native; do
    flags=()
    if [[ "$src" != native ]]; then flags=(-DSEED); fi
    cc -Wall -Wextra -Werror -g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer \
        -I"$src" -I"$ssl/include" -I"$zstd/include" -I"$lz" -DLP_FRAMES -DLP_HOST_TRANSFORMS \
        -DLZ4_MEMORY_USAGE=12 ${flags[@]+"${flags[@]}"} spec/unify/legacy.c "$src/tree.c" "$lz/lz4.c" \
        -L"$ssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$tmp/test"
    UBSAN_OPTIONS=halt_on_error=1 "$tmp/test" "$tmp/key" "$tmp/image"
done
