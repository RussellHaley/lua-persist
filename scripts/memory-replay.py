"""Prepare historical Lua modules from the delivery revision without editing it."""
import shutil,subprocess,tempfile,sys
from pathlib import Path
root=Path(__file__).resolve().parents[1]
out=root/'build/memory'
out.mkdir(parents=True,exist_ok=True)
for i in range(6):
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        src=Path(tmp)
        shutil.copytree(root/'persist',src/'persist')
        if i<6:
            subprocess.run(['patch','-s','-p1','-i',root/f'spec/memory/versions/{i}.patch'],cwd=src,check=True,timeout=15)
        shutil.copytree(src/'persist',out/str(i)/'persist',dirs_exist_ok=True)
if '--prepare' not in sys.argv:
    for i in range(7):
        subprocess.run([sys.executable,'scripts/memory.py',str(i)],cwd=root,check=True,timeout=360)
