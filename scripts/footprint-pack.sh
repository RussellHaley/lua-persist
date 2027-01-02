#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
out=build/footprint
cc -O2 -Ibuild/memory/lua spec/footprint/compile.c build/memory/lua.o -lm -o "$out/compiler"
for root in "$@"; do
    for input in "$root"/persist/{,providers/,query/}*.lua; do
        [[ -f "$input" ]] || continue
        mkdir -p "$(dirname "$root/packed/${input#"$root"/}")"
        "$out/compiler" "$input" > "$root/packed/${input#"$root"/}"
    done
done
