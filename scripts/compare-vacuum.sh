#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/compare
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
tmp=$(mktemp -d "$out/vacuum.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
sed 's/exec("PRAGMA incremental_vacuum;")/exec("VACUUM;")/' spec/compare/sql.c >"$tmp/full.c"
grep -q 'exec("VACUUM;")' "$tmp/full.c"
cc -O2 -Ispec/five -I"$phone/third_party/sqlite" "$tmp/full.c" build/sql-{kv,vfs}.o -o "$tmp/full"
for pattern in purge scattered; do
    if "$tmp/full" "$tmp/$pattern" "$pattern" "$out/bodies" vacuum >"$out/$pattern.log" 2>&1; then
        grep -q '^PASS' "$out/$pattern.log"
    else
        grep -q '^SQLite 7 out of memory' "$out/$pattern.log" || { cat "$out/$pattern.log"; exit 1; }
    fi
    cat "$out/$pattern.log"
done
