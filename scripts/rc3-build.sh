#!/bin/bash
set -eu
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
openssl=$(brew --prefix openssl@3)
mkdir -p build/rc3
sh scripts/build-lmdb.sh
bash scripts/cost-build.sh
cc -O2 -bundle -undefined dynamic_lookup -I"$phone/simulator" -I"$phone/services" -I"$openssl/include" $(pkg-config --cflags lua) spec/rc3/fixture.c "$phone/simulator"/{vault,record_protection}.c -framework Security -L"$openssl/lib" -lcrypto -o build/rc3/fixture.so
src=build/lmdb/libraries/liblmdb
for unit in mdb midl; do
    cc -O2 -I"$src" -include spec/rc3/meter.h -c "$src/$unit.c" -o "build/rc3/$unit.o"
done
sed '/^int luaopen_lp_lmdb/i\
size_t live_bytes,high_bytes,written;\
static int meter(lua_State *L) {lua_pushinteger(L,written);lua_pushinteger(L,live_bytes);lua_pushinteger(L,high_bytes);high_bytes=live_bytes;return 3;}
 /lua_newtable(L); lua_pushcfunction(L,open_env)/i\
    lua_register(L,"meter",meter);
' native/lp_lmdb.c >build/rc3/measured.c
cc -O2 -bundle -undefined dynamic_lookup $(pkg-config --cflags lua) -I"$src" build/rc3/{measured.c,mdb.o,midl.o} -pthread -o build/rc3/lp_lmdb.so
