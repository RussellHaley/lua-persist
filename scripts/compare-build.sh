#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/compare
mkdir -p "$out"
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
openssl=${OPENSSL_ROOT:-$(brew --prefix openssl@3)}
zstd=${ZSTD_ROOT:-$(brew --prefix zstd)}
lm=build/lmdb/libraries/liblmdb
sed '/^int main/i\
extern void register_compare(lua_State *);
 /lua_register(L,"clock_ns"/i\
    register_compare(L);
' spec/memory/runner.c >"$out/runner.c"
flags=(-O2 -Wall -Wextra -Werror -Ibuild/memory/lua -Ispec/five -I"$phone/third_party/sqlite" -I"$lm")
cc "${flags[@]}" spec/compare/sql.c build/sql-{kv,vfs}.o -o "$out/raw"
cc -O2 -I"$lm" -c "$lm/mdb.c" -o "$out/mdb.o"
cc -O2 -I"$lm" -c "$lm/midl.c" -o "$out/midl.o"
cc "${flags[@]}" -I"$openssl/include" -I"$zstd/include" -Ibuild/study/deps/lz4/lib -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLZ4_MEMORY_USAGE=12 \
    -Inative "$out/runner.c" spec/reclaim/meter.c native/lp_native.c build/memory/lua.o build/sql-{kv,vfs}.o build/study/lz4.o \
    -DLUA_BINDING spec/compare/sql.c build/five/lmdb.c "$out"/{mdb,midl}.o -pthread \
    -L"$openssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$out/runner"
"$out/runner" spec/compare/fixture.lua "$out/bodies"
