#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
src=${LUA_SRC:-$phone/third_party/lua}
flags="-g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer"
cc $flags -I"$src" -DMAKE_LIB -c "$src/onelua.c" -o build/lp-lua.o
cc $flags -I"$src" -I"$phone/third_party/sqlite" -DLP_NATIVE -DLP_CRASH_TEST spec/runner.c native/{tree,lp_native}.c build/{lp-lua,sql-kv,sql-vfs}.o -o build/crash-runner -lm -pthread
export UBSAN_OPTIONS=halt_on_error=1
python3 scripts/crash.py
tmp=$(mktemp -d build/check.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
for provider in tree mapped sqlite; do
    build/crash-runner spec/run.lua "$provider" "$tmp/$provider"
    build/crash-runner spec/model.lua "$provider" "$tmp/$provider-model" 500
    build/crash-runner spec/bench.lua "$provider" "$tmp/$provider-perf" >/dev/null
done
