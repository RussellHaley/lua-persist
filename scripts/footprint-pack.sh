#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
out=build/footprint
cc -O2 -Ibuild/memory/lua spec/footprint/compile.c build/memory/lua.o -lm -o "$out/compiler"
for root in "$@"; do
    mkdir -p "$root/packed/persist/providers"
    for input in "$root"/persist/{,providers/}*.lua; do
        "$out/compiler" "$input" > "$root/packed/${input#"$root"/}"
    done
done
