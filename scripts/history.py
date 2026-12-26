"""Stage frozen Lua inputs without applying historical patches to newer SDK code."""
from pathlib import Path
import hashlib,json,shutil,tempfile
def stage(name):
    dest=Path('build')/name
    dest.mkdir(parents=True,exist_ok=True)
    inputs=json.loads(Path('spec/history/inputs.json').read_text())[name]
    with tempfile.TemporaryDirectory(dir=dest) as tmp:
        for target,(src,sha) in inputs.items():
            data=Path(src).read_bytes()
            if hashlib.sha256(data).hexdigest()!=sha:
                raise ValueError('historical fixture changed: '+src)
            path=Path(tmp)/target
            path.parent.mkdir(parents=True,exist_ok=True)
            path.write_bytes(data)
        shutil.copytree(Path(tmp)/'persist',dest/'persist',dirs_exist_ok=True)
