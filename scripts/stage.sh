#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
source "$phone/tools/env.sh"
stage=$PWD/build/native-sim
if [[ ${LP_STUDY:-0} == 1 ]]; then stage=$PWD/build/study-sim; fi
if [[ ${LP_LARGE_STUDY:-0} == 1 ]]; then
    LP_STUDY=1
    stage=$PWD/build/large-sim
    if [[ ${LP_RAM32_SIM:-0} == 1 ]]; then stage=$PWD/build/ram32-sim; fi
fi
mkdir -p "$stage"/{nuttx,apps}
if [ ! -f "$stage/prepared" ]; then
    for dir in apps nuttx; do
        git -C "$phone/$dir" archive HEAD | tar -x -C "$stage/$dir"
    done
    patch -d "$stage/apps" -p1 < "$phone/database/prototype/patches/sqlite-lock-guard.patch"
    mkdir -p "$stage/apps/interpreters/lua/lua"
    cp "$phone/apps/interpreters/lua/v5.4.8.tar.gz" "$stage/apps/interpreters/lua/"
    tar -xzf "$stage/apps/interpreters/lua/v5.4.8.tar.gz" --strip-components=1 -C "$stage/apps/interpreters/lua/lua"
    touch "$stage/prepared"
fi
app="$stage/apps/lp"
mkdir -p "$app"
cp native/nuttx/* "$app/"
if [[ ${LP_RAM32_SIM:-0} == 1 ]]; then
    [[ ${LP_LARGE_STUDY:-0} == 1 ]]
    printf '\nCFLAGS += -DLP_INTERNAL_RAM32 -DLP_RAM32_HOST_TEST\n' >> "$app/Makefile"
fi
if [[ ${LP_STUDY:-0} == 1 ]]; then
    deps=$PWD/build/study/deps
    cp native/{lp_mbed_config.h,frames.inc,large.inc,spill_buffer.inc} "$app/"
    cp "$deps"/lz4/lib/lz4.{c,h} "$app/"
    cp "$deps"/mbedtls/library/{aes,gcm,block_cipher,platform_util,constant_time}.c "$app/"
    for dir in library include; do
        test -e "$app/$dir" || ln -s "$deps/mbedtls/$dir" "$app/$dir"
    done
fi
for f in tree.c tree.h storage.h storage.inc lp_native.c compact.inc cursor.inc read.inc spill.inc window.inc; do
    cp "native/$f" "$app/"
done
cp "$phone"/third_party/sqlite/sqlite3.{c,h} "$app/"
cp "$phone"/database/prototype/{phone_vfs.c,phone_sqlite_config.h} "$app/"
python3 scripts/vfs.py "$phone/database/prototype/phone_vfs.c" "$app/phone_vfs.c"
if [ ! -f "$stage/nuttx/.config" ]; then
    cp "$phone/configs/sim-macos/defconfig" "$stage/nuttx/.config"
    printf '\nCONFIG_FS_LOCK_BUCKET_SIZE=8\nCONFIG_LP_PROBE=y\n' >> "$stage/nuttx/.config"
    if [[ ${LP_LARGE_STUDY:-0} == 1 ]]; then
        printf '\nCONFIG_FS_LARGEFILE=y\n' >> "$stage/nuttx/.config"
    fi
    ln -s boards/sim/sim/sim/scripts/Make.defs "$stage/nuttx/Make.defs"
    gmake -C "$stage/nuttx" olddefconfig
fi
cp "$phone/nuttx/.version" "$stage/nuttx/.version"
rm -f "$stage/apps/libapps.a"
find "$stage/apps" -name .built -delete
gmake -C "$stage/nuttx" -j8
