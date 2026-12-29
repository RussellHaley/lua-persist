#!/usr/bin/env bash
# Independent Lua + native tree build. No SQLite headers, VFS or linkage.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/tree-only
mkdir -p "$out"
read -r -a inc <<<"$(pkg-config --cflags lua)"
flags=(-shared)
if [[ $(uname) == Darwin ]]; then flags=(-bundle -undefined dynamic_lookup); fi
"${CC:-cc}" -Os -fPIC -Wall -Wextra -Werror -DLP_NO_SQLITE "${inc[@]}" "${flags[@]}" \
    native/tree.c native/lp_native.c -o "$out/lp_native.so"
if nm -u "$out/lp_native.so" | grep 'sqlite3_'; then exit 1; fi
export LUA_CPATH="./$out/?.so"
work=$(mktemp -d "$out"/test.XXXXXX)
trap 'rm -rf "$work"' EXIT
LP_TEST_PATH="$work/forbidden" lua -e 'local ok,e=pcall(require("persist").open,os.getenv("LP_TEST_PATH"),{provider="sqlite"})
    assert(not ok and tostring(e):find("PERSIST.SQLITE_UNAVAILABLE",1,true))'
lua spec/sdk/update07.lua tree "$work/patch"
lua spec/sdk/native-batch.lua tree "$work/read"
lua spec/sdk/compound-window.lua tree "$work/window"

# With host dependencies staged, exercise the encrypted form as well.
if [[ -f build/study/deps/lz4/lib/lz4.c ]]; then
    source platform/host/env.sh
    read -r -a crypto <<<"$(pkg-config --cflags --libs openssl libzstd)"
    lz=build/study/deps/lz4/lib
    mkdir "$work/encrypted"
    "${CC:-cc}" -Os -fPIC -Wall -Wextra -Werror -DLP_NO_SQLITE "${inc[@]}" "${flags[@]}" \
        -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLP_INTERNAL_RAM32 -DLP_RAM32_HOST_TEST \
        -DLZ4_MEMORY_USAGE=12 -I"$lz" native/tree.c native/lp_native.c "$lz/lz4.c" \
        "${crypto[@]}" -o "$work/encrypted/lp_native.so"
    if nm -u "$work/encrypted/lp_native.so" | grep 'sqlite3_'; then exit 1; fi
    umask 077
    head -c32 /dev/urandom > "$work/key"
    export LUA_CPATH="./$work/encrypted/?.so"
    for test in update07 native-batch compound-window; do
        lua "spec/sdk/$test.lua" tree "$work/encrypted/$test" "$work/key"
    done
fi
