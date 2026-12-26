#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/ram32
mkdir -p "$out"
for cpu in cortex-m33 cortex-m55; do
    obj=$out/$cpu.o
    arm-none-eabi-gcc -mcpu="$cpu" -mthumb -std=gnu11 -Os -Wall -Wextra -Werror -fstack-usage \
        -D__NuttX__ -DLP_FRAMES -DLP_INTERNAL_RAM32 -DLZ4_MEMORY_USAGE=12 \
        -Ibuild/study/deps/lz4/lib -Inative -c native/tree.c -o "$obj"
    arm-none-eabi-objdump -h "$obj" | grep .lp_internal
    arm-none-eabi-nm -u "$obj" | grep __lp_sram
    test "$(arm-none-eabi-size -A "$obj" | awk '$1==".lp_internal"{print $2}')" = 393216
done
for cpu in cortex-m33 cortex-m55; do
    # Resolve only the pool placement. No board firmware is produced.
    arm-none-eabi-objcopy -j .lp_internal "$out/$cpu.o" "$out/$cpu-pool.o"
    arm-none-eabi-ld -T spec/ram32/link.ld "$out/$cpu-pool.o" -o "$out/$cpu-pool.elf"
    arm-none-eabi-objdump -h "$out/$cpu-pool.elf" | grep '.lp_internal .*00060000  *20000000'
    sed 's/LENGTH = 384K/LENGTH = 383K/' spec/ram32/link.ld >"$out/tiny.ld"
    if arm-none-eabi-ld -T "$out/tiny.ld" "$out/$cpu-pool.o" -o "$out/oversize.elf" 2>"$out/$cpu-rejection.log"; then exit 1; fi
    grep -E 'overflowed|will not fit' "$out/$cpu-rejection.log"
    echo "PASS $cpu synthetic placement and undersized region rejection"
done
