#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
out=build/memory
mkdir -p "$out/lua"
cp "$phone/third_party/lua/"*.[ch] "$out/lua/"
python3 - <<'PY'
from pathlib import Path
p=Path('build/memory/lua/lgc.c')
s=p.read_text()
for name in ['luaC_step','luaC_fullgc']:
    a=s.index('{',s.index('void '+name+' ('))+1
    b=s.index('\n}',a)
    s=s[:a]+'\n  profile_enter();'+s[a:b]+'\n  profile_leave();'+s[b:]
p.write_text('extern void profile_enter(void),profile_leave(void);\n'+s)
PY
openssl=${OPENSSL_ROOT:-$(brew --prefix openssl@3)}
zstd=${ZSTD_ROOT:-$(brew --prefix zstd)}
cc -O2 -DMAKE_LIB -I"$out/lua" -c "$out/lua/onelua.c" -o "$out/lua.o"
cc -O2 -Wall -Wextra -Werror -I"$out/lua" -Ispec/five -I"$phone/third_party/sqlite" \
  -I"$openssl/include" -I"$zstd/include" -Ibuild/study/deps/lz4/lib -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLZ4_MEMORY_USAGE=12 \
  spec/memory/runner.c native/{tree,lp_native}.c "$out/lua.o" build/sql-{kv,vfs}.o build/study/lz4.o \
  -L"$openssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$out/runner"
