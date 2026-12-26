#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d build/unify/check.XXXXXX)
trap 'rm -rf "$work"' EXIT
umask 077
head -c32 /dev/urandom >"$work/key"
python3 scripts/handoff-replay.py
LP_SANITIZE=1 python3 scripts/scale.py check
bash scripts/transforms.sh sanitize
for t in reclaim/check footprint/space; do
    UBSAN_OPTIONS=halt_on_error=1 build/study/runner "spec/$t.lua" tree "$work/${t%/*}" lz4 "$work/key"
done
LUA_CPATH='build/?.so;;' bash scripts/test.sh memory file tree mapped sqlite lmdb
python3 scripts/rc3.py
