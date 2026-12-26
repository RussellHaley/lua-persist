#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
src=$phone/third_party/sqlite
proto=$phone/database/prototype
inc=${LUA_INCLUDE:-$(pkg-config --variable=includedir lua)}
mkdir -p build
common=(-O2 -fPIC -I"$inc" -I"$src" -I"$proto" -DPHONE_SQLITE_LEAN=1 -DSQLITE_CUSTOM_INCLUDE=phone_sqlite_config.h)
if [[ ! -f build/sql-kv.o || $src/sqlite3.c -nt build/sql-kv.o || $proto/phone_sqlite_config.h -nt build/sql-kv.o ]]; then
    cc "${common[@]}" -c "$src/sqlite3.c" -o build/sql-kv.o
fi
python3 scripts/vfs.py "$proto/phone_vfs.c" build/bench-vfs.c
cc "${common[@]}" -c build/bench-vfs.c -o build/sql-vfs.o
flags=(-shared)
if [[ $(uname) == Darwin ]]; then flags=(-bundle -undefined dynamic_lookup); fi
cc "${common[@]}" "${flags[@]}" -Wall -Wextra -Werror native/{tree,lp_native}.c build/sql-{kv,vfs}.o -o build/lp_native.so
