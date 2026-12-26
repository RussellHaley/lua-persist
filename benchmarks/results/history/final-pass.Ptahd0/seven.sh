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
cc "${flags[@]}" spec/seven/raw.c build/sql-{kv,vfs}.o -o build/final-pass.Ptahd0/raw
cc "${flags[@]}" -DLUA_BINDING "${shared[@]}" spec/seven/raw.c build/sql-{kv,vfs}.o -o build/final-pass.Ptahd0/direct.so
python3 build/final-pass.Ptahd0/seven.py "$1"
