#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/media
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
openssl=${OPENSSL_ROOT:-$(brew --prefix openssl@3)}
zstd=${ZSTD_ROOT:-$(brew --prefix zstd)}
lz=build/study/deps/lz4/lib
tmp=$(mktemp -d build/media/check.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
umask 077
head -c 32 /dev/urandom >"$tmp/key"
cc -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer -Inative \
  -I"$phone/third_party/lua" -I"$phone/third_party/sqlite" -I"$openssl/include" -I"$zstd/include" -I"$lz" \
  -DWITH_LUA -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLZ4_MEMORY_USAGE=12 spec/media/device.c \
  native/{lp_native,tree}.c build/{lp-lua,sql-kv,sql-vfs}.o build/study/lz4.o \
  -L"$openssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$tmp/check"
UBSAN_OPTIONS=halt_on_error=1 "$tmp/check" "$tmp/key"
