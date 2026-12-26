#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
out=build/footprint
mkdir -p "$out"
cp -R build/memory/lua "$out/"
python3 - <<'PY'
from pathlib import Path
out=Path('build/footprint')
p=out/'lua/loadlib.c'
s=p.read_text().replace('static int ll_require (lua_State *L) {','static int original_require (lua_State *L) {')
a=s.index('static int original_require')
end=s.index('\n}',a)+2
s=s[:end]+'''
extern unsigned origin(const char *);
extern void restore_origin(unsigned);
static int ll_require(lua_State *L) {
    unsigned saved=origin(luaL_checkstring(L,1));
    int n=original_require(L);
    restore_origin(saved);
    return n;
}
'''+s[end:]
p.write_text(s)
s=Path('spec/memory/runner.c').read_text()
s=s[:s.index('static void *track')]+Path('spec/footprint/origins.inc').read_text()+s[s.index('static int clock_ns'):]
s=s.replace('lua_State *L=lua_newstate(track,NULL);','origin("VM and libraries");lua_State *L=lua_newstate(tagged,NULL);')
s=s.replace('    int rc=luaL_dofile','    lua_register(L,"phase",phase); origin("Harness");\n    int rc=luaL_dofile')
s=s.replace('    printf("KEPT','    breakdown();\n    printf("KEPT')
(out/'tag.c').write_text(s)
PY
cc -O2 -DMAKE_LIB -I"$out/lua" -c "$out/lua/onelua.c" -o "$out/tag.o"
openssl=${OPENSSL_ROOT:-$(brew --prefix openssl@3)}
zstd=${ZSTD_ROOT:-$(brew --prefix zstd)}
for version in "$@"; do
    dest="$out/$version"
    case "$version" in 4|modules|release|trim) bash scripts/footprint-pack.sh "$dest";; esac
    for variant in tag runner; do
        src="$out/tag.c"; obj="$out/tag.o"
        if [ "$variant" = runner ]; then src=spec/memory/runner.c; obj=build/memory/lua.o; fi
        cc -O2 -Wall -Wextra -Werror -I"$out/lua" -Ispec/five -I"$phone/third_party/sqlite" \
          -I"$openssl/include" -I"$zstd/include" -Ibuild/study/deps/lz4/lib -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLZ4_MEMORY_USAGE=12 \
          "$src" "$dest/native/tree.c" "$dest/native/lp_native.c" "$obj" build/sql-{kv,vfs}.o build/study/lz4.o \
          -L"$openssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$dest/$variant"
    done
done
