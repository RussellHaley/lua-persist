#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/media
mkdir -p "$out"
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
openssl=${OPENSSL_ROOT:-$(brew --prefix openssl@3)}
zstd=${ZSTD_ROOT:-$(brew --prefix zstd)}
lm=build/lmdb/libraries/liblmdb
sed '/^int main/i\
extern int luaopen_lp_lmdb(lua_State *);
 /lua_register(L,"clock_ns"/i\
    luaL_requiref(L,"lp_lmdb",luaopen_lp_lmdb,0);lua_pop(L,1);
' spec/memory/runner.c >"$out/runner.c"
flags=(-O2 -Wall -Wextra -Werror -Ibuild/memory/lua -Ispec/five -I"$phone/third_party/sqlite" -I"$lm")
cc "${flags[@]}" spec/media/raw.c build/sql-{kv,vfs}.o -o "$out/raw"
for ver in baseline storage portable final; do
  dest="$out/read-$ver"
  mkdir -p "$dest"
  cp -R native persist "$dest/"
  case "$ver" in baseline|storage) (cd "$dest" && patch -s -p1 <../../../spec/media/"$ver".patch);; esac
  extra=(-DLP_READ_TEST)
  if [ "$ver" = portable ]; then extra+=(-DLP_PORTABLE_CRC); fi
  cc "${flags[@]}" "${extra[@]}" -I"$openssl/include" -I"$zstd/include" -Ibuild/study/deps/lz4/lib -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLZ4_MEMORY_USAGE=12 \
    "$out/runner.c" "$dest"/native/{lp_native,tree}.c build/memory/lua.o build/sql-{kv,vfs}.o build/study/lz4.o \
    build/five/lmdb.c build/compare/{mdb,midl}.o -pthread -L"$openssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$dest/runner"
done
