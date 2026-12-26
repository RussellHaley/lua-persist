#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/scale
temp=$(mktemp -d build/scale/dev.XXXXXX)
trap 'rm -rf "$temp"' EXIT
umask 077
head -c 32 /dev/urandom >"$temp/key"
ssl=$(brew --prefix openssl@3)
zstd=$(brew --prefix zstd)
lz=build/study/deps/lz4/lib
cc -Wall -Wextra -Werror -g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer \
    -Inative -I"$ssl/include" -I"$zstd/include" -I"$lz" -DLP_FRAMES -DLP_HOST_TRANSFORMS \
    -DLZ4_MEMORY_USAGE=12 spec/scale/device.c native/tree.c "$lz/lz4.c" \
    -L"$ssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$temp/test"
UBSAN_OPTIONS=halt_on_error=1 "$temp/test" "$temp/key"
