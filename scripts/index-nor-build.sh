#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source platform/host/env.sh
read -r -a inc <<<"$(pkg-config --cflags lua sqlite3 openssl libzstd)"
read -r -a libs <<<"$(pkg-config --libs lua sqlite3 openssl libzstd)"
"${CC:-cc}" -O2 -Wall -Wextra -Werror "${inc[@]}" -Inative -Ibuild/study/deps/lz4/lib \
    -DLP_INDEX_NOR -DLP_FRAMES -DLP_HOST_TRANSFORMS -DLP_INTERNAL_RAM32 -DLP_RAM32_HOST_TEST \
    -DLZ4_MEMORY_USAGE=12 benchmarks/{workloads/runner,index-device}.c native/tree.c \
    platform/host/binding.c build/host/lz4.o "${libs[@]}" -o build/host/index-nor
