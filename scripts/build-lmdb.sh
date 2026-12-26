#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
if [ ! -d build/lmdb ]; then
    git clone --depth 1 --branch LMDB_0.9.33 https://github.com/LMDB/lmdb.git build/lmdb
fi
test "$(git -C build/lmdb rev-parse HEAD)" = 3a29a24777c82a0165de813ae696a5068b5add30
src=build/lmdb/libraries/liblmdb
inc=${LUA_INCLUDE:-$(pkg-config --variable=includedir lua)}
flags="-shared -fPIC"
if [ "$(uname)" = Darwin ]; then flags="-bundle -undefined dynamic_lookup"; fi
cc -I"$inc" -I"$src" -Wall -Wextra -Werror -fPIC -c native/lp_lmdb.c -o build/lp.o
cc $flags -O2 -I"$src" build/lp.o "$src/mdb.c" "$src/midl.c" -pthread -o build/lp_lmdb.so
