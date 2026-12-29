#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/tune
temp=$(mktemp -d build/tune/dev.XXXXXX)
trap 'rm -rf "$temp"' EXIT
umask 077
head -c 32 /dev/urandom >"$temp/key"
ssl=$(brew --prefix openssl@3)
zstd=$(brew --prefix zstd)
lz=build/study/deps/lz4/lib
cc -Wall -Wextra -Werror -g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer \
    -Inative -I"$ssl/include" -I"$zstd/include" -I"$lz" -DLP_FRAMES -DLP_HOST_TRANSFORMS \
    -DLZ4_MEMORY_USAGE=12 spec/tune/api.c native/tree.c "$lz/lz4.c" \
    -L"$ssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$temp/test"
UBSAN_OPTIONS=halt_on_error=1 "$temp/test" "$temp/db" "$temp/key"
for mode in 0 1; do
    flags=()
    if [[ "$mode" == 1 ]]; then flags=(-DLP_SCALAR_DELTA); fi
    cc -Wall -Wextra -Werror -g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer \
        -Inative -I"$ssl/include" -I"$zstd/include" -I"$lz" -DLP_FRAMES -DLP_HOST_TRANSFORMS \
        -DLZ4_MEMORY_USAGE=12 ${flags[@]+"${flags[@]}"} spec/tune/equiv.c "$lz/lz4.c" \
        -L"$ssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$temp/codec"
    UBSAN_OPTIONS=halt_on_error=1 "$temp/codec" "$temp/spill-$mode" "$temp/key"
done
