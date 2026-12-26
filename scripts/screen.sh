#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
n=${PHONE_ROOT:-$HOME/feature-phone/software}/nuttx
d=build/study/deps
tmp=$(mktemp -d build/study/screen.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/nuttx"
touch "$tmp/nuttx/config.h"
cp "$n/include/lzf.h" "$tmp/"
cc -O2 -DHEATSHRINK_DYNAMIC_ALLOC=0 -DLZ4_MEMORY_USAGE=12 -I"$d/lz4/lib" -I"$d/heatshrink" -I"$d/fastlz" \
  -I"$tmp" -I"$n/libs/libc" -DFAR= -Dbegin_packed_struct= -Dend_packed_struct= -DCONFIG_LIBC_LZF -DCONFIG_LIBC_LZF_ALIGN \
  -DCONFIG_LIBC_LZF_HLOG=12 '-Dset_errno(x)=(errno=(x))' spec/study/screen.c "$d/heatshrink"/heatshrink_{encoder,decoder}.c \
  "$d/fastlz/fastlz.c" "$n/libs/libc"/lzf/lzf_{c,d}.c build/study/lz4.o -o "$tmp/screen"
build/five/runner spec/study/bench.lua tree compact "$tmp/db" plain >/dev/null
python3 - "$tmp" <<'PY'
import struct,sys,subprocess
from pathlib import Path
folder=Path(sys.argv[1])
data=(folder/'db').read_bytes()
seq,root=max(struct.unpack_from('<II',data,pos+8) for pos in (0,4096))
seen=set()
def collect(i):
    assert i not in seen and i>=2
    seen.add(i)
    p=data[i*4096:i*4096+4096]
    n,branch=struct.unpack_from('<HB',p,4)
    if n>=16: out.write(struct.pack('<i',n)+p[:n])
    if branch:
        j=12
        while j<n:
            a,b=struct.unpack_from('<HH',p,j)
            assert b==4
            collect(struct.unpack_from('<I',p,j+4+a)[0])
            j+=4+a+b
with (folder/'pages').open('wb') as out: collect(root)
with (folder.parent/'screen.csv').open('w') as f:
    print('trial,codec,pages,raw,encoded,rounded,compress_ns,decompress_ns,static_bytes',file=f)
    for trial in range(3):
        with (folder/'pages').open('rb') as src:
            for line in subprocess.check_output([folder/'screen'],stdin=src,timeout=30,text=True).splitlines():
                print(trial+1,line,sep=',',file=f)
PY
