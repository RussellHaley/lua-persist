import tempfile,scale
from pathlib import Path
scale.out=Path('build/tune').resolve()
with tempfile.TemporaryDirectory(dir=scale.out) as tmp:
    print(scale.run('final','spec/tune/contracts.lua',tmp+'/db'))
import os
with tempfile.TemporaryDirectory(dir=scale.out) as tmp:
    src=Path(tmp)/'source'
    scale.run('../unify/base','spec/unify/check.lua',src,'seed','100')
    original=src.read_bytes()
    def step(phase,status=0):
        output=scale.run('final','spec/tune/activation.lua',src,phase,code=status)
        assert src.read_bytes()==original
        if output:print(output)
    for hook,status,phase in [('LP_STOP_PAGES',81,'before'),('LP_STOP_ROOT',82,'after')]:
        os.environ[hook]='1'
        try:step('start',status)
        finally:del os.environ[hook]
        step(phase)
        step('verify')
        (Path(tmp)/'source.new').unlink()
