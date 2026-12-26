#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/memguard
for cpu in cortex-m33 cortex-m55; do
    arm-none-eabi-gcc -mcpu="$cpu" -mthumb -Os -fstack-usage -D__NuttX__ -DLP_FRAMES \
      -DLZ4_MEMORY_USAGE=12 -Ibuild/study/deps/lz4/lib -Inative -c spec/memguard/sizes.c -o "build/memguard/$cpu.o"
    arm-none-eabi-nm -S -t d "build/memguard/$cpu.o" | grep ' B ' | tee "build/memguard/$cpu.txt"
done
