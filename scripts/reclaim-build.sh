#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
out=build/reclaim
mkdir -p "$out"
openssl=${OPENSSL_ROOT:-$(brew --prefix openssl@3)}
zstd=${ZSTD_ROOT:-$(brew --prefix zstd)}
sed '/^int main/i\
extern int tree_sample(lua_State *);
 /lua_register(L,"clock_ns"/i\
    lua_register(L,"tree_sample",tree_sample);
' spec/memory/runner.c >"$out/runner.c"
cc -O2 -Wall -Wextra -Werror -Ibuild/memory/lua -Ispec/five -I"$phone/third_party/sqlite" \
    -I"$openssl/include" -I"$zstd/include" -Ibuild/study/deps/lz4/lib -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLZ4_MEMORY_USAGE=12 \
    -Inative "$out/runner.c" spec/reclaim/meter.c native/lp_native.c build/memory/lua.o build/sql-{kv,vfs}.o build/study/lz4.o \
    -L"$openssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$out/runner"
