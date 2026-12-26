#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
bash scripts/native.sh
sh scripts/build-lmdb.sh
mkdir -p build/five
opts=(-Wall -Wextra -Werror -O2 -I"$phone/third_party/sqlite" -I"$(pkg-config --variable=includedir lua)")
flags=(-shared -fPIC)
if [[ $(uname) == Darwin ]]; then flags=(-bundle -undefined dynamic_lookup); fi
cc "${opts[@]}" spec/five/raw.c build/sql-{kv,vfs}.o -o build/five/raw
cc "${opts[@]}" -DLUA_BINDING "${flags[@]}" spec/five/raw.c build/sql-{kv,vfs}.o -o build/five/direct.so
cc "${opts[@]}" spec/five/runner.c $(pkg-config --libs lua) -o build/five/runner
# Enlarge the test map solely in the private benchmark adapter.
src=build/lmdb/libraries/liblmdb
sed '/check(L,mdb_env_create/a\
    check(L,mdb_env_set_mapsize(e->env,256u*1024*1024));
' native/lp_lmdb.c >build/five/lmdb.c
grep -q mdb_env_set_mapsize build/five/lmdb.c
cc "${opts[@]}" -I"$src" -fPIC -c build/five/lmdb.c -o build/five/lmdb.o
cc "${flags[@]}" -O2 -I"$src" build/five/lmdb.o "$src/mdb.c" "$src/midl.c" -pthread -o build/five/lp_lmdb.so
