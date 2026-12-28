#!/usr/bin/env bash
set -euo pipefail
source platform/host/env.sh
for bin in git make "${CC:-cc}" pkg-config lua luac luarocks python3 typst; do
    command -v "$bin" || { echo "Missing $bin" >&2; exit 1; }
done
python3 -c 'import sys; assert sys.version_info >= (3,9) and __debug__'
pkg-config --atleast-version=3.31 sqlite3
pkg-config --atleast-version=5.4 lua
for lib in lua sqlite3 openssl libzstd; do echo "$lib $(pkg-config --modversion "$lib")"; done
test "$(lua -e 'print(_VERSION:sub(5))')" = "$(pkg-config --modversion lua | cut -d. -f1,2)"
typst --version
echo "Host prerequisites present. First build fetches pinned LMDB, LZ4 and Mbed TLS if absent."
