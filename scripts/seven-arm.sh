#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=build/study/deps
out=build/seven/arm
mkdir -p "$out"
hal=$d/stm32u5xx-hal-driver
flags=(-mcpu=cortex-m33 -mthumb -Os -ffunction-sections -fdata-sections -fstack-usage -Wall -Wextra -Werror)
arm-none-eabi-gcc "${flags[@]}" -Ibuild/study/m33 -I"$d/cmsis-device-u5/Include" -I"$d/CMSIS_5/CMSIS/Core/Include" \
    -I"$hal/Inc" -DSTM32U5G9xx -DUSE_HAL_DRIVER -DMBEDTLS_CONFIG_FILE='"lp_mbed_config.h"' -Inative \
    -I"$d/mbedtls/include" -c native/stm32_gcm.c -o "$out/adapter.o"
arm-none-eabi-gcc "${flags[@]}" -D__NuttX__ -DLP_FRAMES -DLP_STM32_LAB -DLZ4_MEMORY_USAGE=12 \
    -I"$d/lz4/lib" -c native/tree.c -o "$out/tree.o"
arm-none-eabi-ld -r "$out"/{tree,adapter}.o build/study/m33/{stm32u5xx_hal_cryp,stm32u5xx_hal_cryp_ex,stm32u5xx_hal_rng,lz4,aes,gcm,block_cipher,constant_time,platform_util}.o -o "$out/lab.o"
arm-none-eabi-nm -u "$out/lab.o" > "$out/externals.txt"
if grep -E '(lp_stm32_|HAL_CRYP|HAL_RNG|mbedtls_|LZ4_)' "$out/externals.txt"; then exit 1; fi
arm-none-eabi-size "$out"/{adapter,tree}.o
