#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
src=${LUA_SRC:-$HOME/feature-phone/software/third_party/lua}
lmdb=build/lmdb/libraries/liblmdb
flags="-g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer"
cc $flags -I"$src" -I"$lmdb" -c native/lp_lmdb.c -o build/adapter-sanitized.o
# Link the pinned LMDB reference and interpreter into a disposable test runner.
cc -O1 -I"$lmdb" -c "$lmdb/mdb.c" -o build/mdb.o
cc -O1 -I"$lmdb" -c "$lmdb/midl.c" -o build/midl.o
cc $flags -I"$src" -DMAKE_LIB -c "$src/onelua.c" -o build/runner.o
cc $flags -I"$src" spec/runner.c build/runner.o build/adapter-sanitized.o build/mdb.o build/midl.o -o build/runner -lm -pthread
tmp=$(mktemp -d build/asan.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
export UBSAN_OPTIONS=halt_on_error=1
build/runner spec/run.lua lmdb "$tmp/db"
build/runner spec/run.lua lmdb "$tmp/db" reopen
build/runner spec/model.lua lmdb "$tmp/model"
build/runner spec/faults.lua "$tmp/damage"
build/runner spec/sdk/contract.lua lmdb "$tmp/sdk" binary
build/runner spec/cost/layout.lua lmdb "$tmp/dense"
build/runner spec/cost/count.lua lmdb "$tmp/count"
