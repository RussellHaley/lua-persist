"""Check the benchmark's Lua and C ID expressions against the same integer reference."""
import subprocess as sp
from pathlib import Path
for n in [10000,100000]:
    state=73421
    expected=[]
    for i in range(4000):
        state=(state*1664525+1013904223)%2**32
        expected.append(1+state*n//2**32)
    text=Path('bulk.lua').read_text().split('timed("random",4000,function()')[1].split('    check(get(k),k)')[0]
    lua=sp.check_output(['lua','-e',f'local nm={n}; local state=73421; for i=1,4000 do '+text+' print(k) end'],text=True)
    c=Path('raw.c').read_text().split('else if(op==-1) {')[1].split('num(GET,1,k)')[0]
    unit='#include <stdio.h>\n#include <stdint.h>\nint main(void) { uint32_t state=73421; int nm='+str(n)+'; for(int i=0;i<4000;i++){'+c+'printf("%d\\n",k);} return 0;}'
    sp.run(['cc','-x','c','-','-o','trace'],input=unit,text=True,check=True)
    actual=sp.check_output(['./trace'],text=True)
    assert lua==actual and list(map(int,actual.splitlines()))==expected
    print('PASS',n,'rows, 4000 matched IDs,',len(set(expected)),'distinct')
