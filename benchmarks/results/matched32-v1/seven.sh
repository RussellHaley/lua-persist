#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bash scripts/five-build.sh
bash scripts/transforms.sh
mkdir -p build/seven
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
flags=(-Wall -Wextra -Werror -O2 -I"$phone/third_party/sqlite" -I"$(pkg-config --variable=includedir lua)" -Ispec/five)
shared=(-shared -fPIC)
if [[ $(uname) == Darwin ]]; then shared=(-bundle -undefined dynamic_lookup); fi
cc "${flags[@]}" build/matched32.CyU4zA/raw.c build/sql-{kv,vfs}.o -o build/matched32.CyU4zA/raw
cc "${flags[@]}" -DLUA_BINDING "${shared[@]}" build/matched32.CyU4zA/raw.c build/sql-{kv,vfs}.o -o build/matched32.CyU4zA/direct.so
D=build/matched32.CyU4zA
mkdir -p "$D/pool"
ssl=$(brew --prefix openssl@3)
zstd=$(brew --prefix zstd)
cc "${flags[@]}" "${shared[@]}" -fPIC -DLP_INTERNAL_RAM32 -DLP_RAM32_HOST_TEST -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLZ4_MEMORY_USAGE=12 -I"$ssl/include" -I"$zstd/include" -Ibuild/study/deps/lz4/lib native/{tree,lp_native}.c build/study/lz4.o build/sql-{kv,vfs}.o -L"$ssl/lib" -L"$zstd/lib" -lcrypto -lzstd -o "$D/pool/lp_native.so"
shasum -a 256 native/{tree.c,tree.h,lp_native.c,frames.inc} "$D"/{raw,direct.so,pool/lp_native.so} build/{study/lp_native.so,five/runner,five/lp_lmdb.so} > "$D/inputs.sha256"
python3 build/matched32.CyU4zA/seven.py "$1"
