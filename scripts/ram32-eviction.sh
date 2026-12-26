#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/branch
mkdir -p "$out"
ssl=$(brew --prefix openssl@3)
zstd=$(brew --prefix zstd)
lz=build/study/deps/lz4/lib
cc -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer \
    -Inative -I"$ssl/include" -I"$zstd/include" -I"$lz" -DLP_FRAMES -DLP_HOST_TRANSFORMS \
    -DLP_INTERNAL_RAM32 -DLP_RAM32_HOST_TEST -DLZ4_MEMORY_USAGE=12 spec/ram32/eviction.c \
    "$lz/lz4.c" -L"$ssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$out/eviction"
UBSAN_OPTIONS=halt_on_error=1 python3 -c 'import subprocess; subprocess.run(["build/branch/eviction"], timeout=15, check=True)'
