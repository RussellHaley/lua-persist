#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=build/study/deps
out=build/study/m33
mkdir -p "$out"
hal=$d/stm32u5xx-hal-driver
cp "$hal/Inc/stm32u5xx_hal_conf_template.h" "$out/stm32u5xx_hal_conf.h"
compile_object() {
  arm-none-eabi-gcc -mcpu=cortex-m33 -mthumb -Os -ffunction-sections -fdata-sections -fstack-usage -c "$@" -o "$out/$(basename "$1" .c).o"
}
for module in cryp cryp_ex rng otfdec; do
  compile_object "$hal/Src/stm32u5xx_hal_$module.c" -I"$out" -I"$d/cmsis-device-u5/Include" -I"$d/CMSIS_5/CMSIS/Core/Include" -I"$hal/Inc" -DSTM32U5G9xx -DUSE_HAL_DRIVER
done
for module in aes gcm block_cipher constant_time platform_util; do
  compile_object "$d/mbedtls/library/$module.c" -DMBEDTLS_CONFIG_FILE='"lp_mbed_config.h"' -Inative -I"$d/mbedtls/include" -I"$d/mbedtls/library"
done
compile_object "$d/lz4/lib/lz4.c" -DLZ4_MEMORY_USAGE=12
compile_object "$d/fastlz/fastlz.c"
for module in encoder decoder; do
  compile_object "$d/heatshrink/heatshrink_$module.c" -DHEATSHRINK_DYNAMIC_ALLOC=0
done
compile_object native/tree.c -D__NuttX__ -DLP_FRAMES -DLZ4_MEMORY_USAGE=12 -I"$d/lz4/lib"
cat >"$out/sizes.c" <<'SRC'
#include "tree.c"
#include <mbedtls/gcm.h>
unsigned char tree_owner[sizeof(Tree)],dirty_node[sizeof(Dirty)],frame_context[sizeof(Frames)],
  gcm_context[sizeof(mbedtls_gcm_context)],lz4_context[sizeof(LZ4_stream_t)];
SRC
arm-none-eabi-gcc -mcpu=cortex-m33 -mthumb -Os -D__NuttX__ -DLP_FRAMES -DLZ4_MEMORY_USAGE=12 \
  -I"$d/lz4/lib" -DMBEDTLS_CONFIG_FILE='"lp_mbed_config.h"' -Inative -I"$d/mbedtls/include" \
  -c "$out/sizes.c" -o "$out/sizes.probe"
echo 'allocation,bytes' >build/study/ram.csv
arm-none-eabi-nm -S -t d "$out/sizes.probe" | awk '$3=="B"{print $4 "," ($2+0)}' >>build/study/ram.csv
python3 - "$out" <<'PY'
from pathlib import Path
import csv,subprocess,sys
folder=Path(sys.argv[1])
with (folder.parent/'arm.csv').open('w') as f:
    w=csv.writer(f,lineterminator='\n')
    w.writerow(['object','text','data','bss','max_frame','function'])
    for obj in sorted(folder.glob('*.o')):
        size=subprocess.check_output(['arm-none-eabi-size',obj],text=True).splitlines()[1].split()
        frames=[line.split('\t') for line in obj.with_suffix('.su').read_text().splitlines()]
        peak,name=max((int(v),k.split(':')[-1]) for k,v,_ in frames)
        w.writerow([obj.stem,*size[:3],peak,name])
PY
