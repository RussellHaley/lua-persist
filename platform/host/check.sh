#!/usr/bin/env bash
# Old fixtures put ./build/*.so first. Isolate so historical phone modules cannot shadow host binaries.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d build/host/check.XXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/build"
cp -R scripts spec persist "$work/"
cp build/host/regression/*.so build/crash-runner "$work/build/"
cp -R build/host/pool build/host/pool-mbedtls "$work/build/"
cd "$work"
case "$1" in
    regression)
        sh scripts/test.sh memory file tree mapped sqlite lmdb
        lua spec/sdk/example.lua ;;
    recovery)
        python3 scripts/crash.py
        umask 077
        head -c32 /dev/urandom > build/key
        LUA_CPATH='./build/pool/?.so' lua spec/ram32/check.lua build/db build/key
        LUA_CPATH='./build/pool/?.so' lua spec/sdk/retire.lua build/retired-db build/key
        head -c32 /dev/urandom > build/wrong-key
        LUA_CPATH='./build/pool/?.so' lua spec/sdk/frame-keyfile.lua build/tampered-db build/key build/wrong-key
        LUA_CPATH='./build/pool-mbedtls/?.so' lua spec/ram32/check.lua build/db-mbedtls build/key
        LUA_CPATH='./build/pool-mbedtls/?.so' lua spec/sdk/frame-keyfile.lua build/tampered-db-mbedtls build/key build/wrong-key ;;
    *) exit 2 ;;
esac
