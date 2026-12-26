#!/bin/bash
# Disposable phone snapshot. Preserve the existing trusted bundle list.
set -euo pipefail
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
out=$PWD/build/rc3
mkdir -p "$out"
tmp=$(mktemp -d "$out/lp-phone.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
src=$tmp/src
mkdir -p "$src/database" "$src/third_party"
cp -R "$phone"/{CMakeLists.txt,examples,configs,ipc,sources.lock.json,architecture,tools,services,simulator,tests,ui} "$src/"
cp -R "$phone"/database/prototype "$src/database/"
cp -R "$phone"/third_party/{lua,sqlite,lvgl} "$src/third_party/"
for name in .venv .tools nuttx apps; do ln -s "$phone/$name" "$src/$name"; done
export PYTHONDONTWRITEBYTECODE=1
JOBS=6 bash "$src/tools/ce-ie-build.sh" sim >"$out/ce-build.log" 2>&1
for mode in OFF ON; do
    cmake -G Ninja -S "$src" -B "$tmp/$mode" -DPHONE_LUAPERSIST_ROOT="$PWD" -DPHONE_SANITIZERS="$mode" >"$out/phone-$mode.build" 2>&1
    cmake --build "$tmp/$mode" -j6 >>"$out/phone-$mode.build" 2>&1
    ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=halt_on_error=1 ctest --test-dir "$tmp/$mode" -j4 --output-on-failure >"$out/phone-$mode.log" 2>&1
    tail -4 "$out/phone-$mode.log"
done
