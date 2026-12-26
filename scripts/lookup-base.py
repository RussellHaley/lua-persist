"""Reconstruct the previous release in an isolated build directory."""
from pathlib import Path
import subprocess,shutil,tempfile
root=Path(__file__).resolve().parents[1]
dest=root/'build/lookup/base'
dest.mkdir(parents=True,exist_ok=True)
with tempfile.TemporaryDirectory(dir=dest.parent) as td:
    work=Path(td)
    for name in ('native','persist','scripts'):
        shutil.copytree(root/name,work/name)
    subprocess.run(['patch','-s','-p1','-i',str(root/'spec/seven/versions/window.patch')],
                   cwd=work,check=True,timeout=15)
    (work/'build/study').mkdir(parents=True)
    (work/'build/study/deps').symlink_to(root/'build/study/deps')
    for build in ('native','transforms'):
        subprocess.run(['bash',f'scripts/{build}.sh'],cwd=work,check=True,timeout=150)
    shutil.copytree(work/'persist',dest/'persist',dirs_exist_ok=True)
    shutil.copy2(work/'build/study/lp_native.so',dest/'lp_native.so')
