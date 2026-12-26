"""Isolate the original RC1 and write-only SDK layers."""
from pathlib import Path
import tempfile,subprocess,shutil
base=Path('build/cost')
base.mkdir(parents=True,exist_ok=True)
for rev in ('rc1','write'):
    with tempfile.TemporaryDirectory(dir=base) as td:
        root=Path(td)
        shutil.copytree("native",root/"native")
        shutil.copytree('persist',root/'persist')
        for mod in ('counts','failure','policy','generation'):
            (root/'persist'/(mod+'.lua')).unlink()
        subprocess.run(['patch','-s','-p1','-i',Path('spec/cost',rev+'.patch').resolve()],cwd=root,check=True)
        shutil.copytree(root/'persist',base/rev/'persist',dirs_exist_ok=True)
