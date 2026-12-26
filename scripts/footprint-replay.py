"""Build independent and cumulative variants in private, replaceable directories."""
from pathlib import Path
import sys,shutil,subprocess,tempfile
out=Path('build/footprint')
out.mkdir(exist_ok=True,parents=True)
revs='0 1 native journal modules 2 3 source 4 current release trim'.split()
for rev in revs:
    with tempfile.TemporaryDirectory(dir=out) as temp:
        for folder in ['native','persist']: shutil.copytree(folder,Path(temp)/folder)
        patch=Path('spec/footprint/versions',rev+'.patch')
        if rev in ('release','trim'): patch=patch.with_name('current.patch')
        subprocess.run(['patch','-s','-p1','-i',patch.resolve()],cwd=temp,check=True,timeout=15)
        for folder in ['native','persist']:
            shutil.copytree(Path(temp)/folder,out/rev/folder,dirs_exist_ok=True)
if '--prepare' not in sys.argv:
    subprocess.run(['bash','scripts/footprint-build.sh',*revs],check=True,timeout=360)
    subprocess.run([sys.executable,'scripts/footprint.py',*revs],check=True,timeout=600)
