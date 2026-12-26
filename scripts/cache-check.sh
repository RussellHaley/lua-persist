#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/cache
tmp=$(mktemp -d build/cache/check.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
umask 077
head -c 32 /dev/urandom >"$tmp/key"
ssl=$(brew --prefix openssl@3)
zstd=$(brew --prefix zstd)
lz=build/study/deps/lz4/lib
cc -Wall -Wextra -Werror -g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer \
    -Inative -I"$ssl/include" -I"$zstd/include" -I"$lz" -DLP_FRAMES -DLP_HOST_TRANSFORMS \
    -DLZ4_MEMORY_USAGE=12 spec/cache-allocator.c native/tree.c "$lz/lz4.c" \
    -L"$ssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$tmp/cache"
UBSAN_OPTIONS=halt_on_error=1 "$tmp/cache" "$tmp/db" "$tmp/key"
LUA_CPATH='build/study/?.so;;' lua spec/cache-check.lua "$tmp/lua" "$tmp/key"
