import scale,tempfile
from pathlib import Path
scale.out=Path('build/unify').resolve()
scale.host.run=scale.run
with tempfile.TemporaryDirectory(dir=scale.out) as temp:
    tmp=Path(temp)
    scale.host.rotate('final',tmp)
    for name in ['errors','layout']:
        print(scale.run('final','spec/handoff/'+name+'.lua',tmp))
    for backend in ['', 'protected','memory','file','sqlite','mapped']:
        print(backend or 'opaque',scale.run('final','spec/handoff/writer.lua',tmp/('writer-'+backend),*([backend] if backend else [])))
