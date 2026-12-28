"""Reconstruct each isolated SDK source tree from the pinned qualification sources."""
from pathlib import Path
import hashlib,shutil,subprocess as sp
out=Path('build/handoff')
out.mkdir(parents=True,exist_ok=True)
def digest(folder):
    h=hashlib.sha256()
    for name in ['native','persist']:
        for path in sorted((folder/name).rglob('*')):
            if path.suffix in ('.c','.inc','.h','.lua'):
                h.update(str(path.relative_to(folder)).encode()+b'\0'+path.read_bytes())
    return h.hexdigest()
if __name__=='__main__':
    from history import stage_reference
    prior=None
    for row in Path('spec/handoff/stages.txt').read_text().splitlines():
        name,expected=row.split()
        dest=out/name
        if prior is None:
            stage_reference(dest)
        else:
            for folder in ['native','persist']:
                shutil.copytree(prior/folder,dest/folder,dirs_exist_ok=True)
        if name!='h12' or digest(dest)!=expected:
            src=Path('spec/scale/base.patch') if name=='h12' else Path('spec/handoff',name+'.patch')
            patch=src.resolve()
            sp.run(['patch','-E','-f','-s','-F','0','-p0','-i',patch],cwd=dest,check=True)
        assert digest(dest)==expected,name
        prior=dest
        print('PASS',name,expected)
    sp.run(['cc','-O2','spec/five/runner.c',*sp.check_output(['pkg-config','--cflags','--libs','lua'],text=True).split(),'-o',out/'runner'],check=True)
