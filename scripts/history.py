"""Stage frozen Lua inputs without applying historical patches to newer SDK code."""
from pathlib import Path
import hashlib,json,shutil,subprocess,tempfile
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

# Historical patch preimages from the original platform qualification.
# Only the reference variants use these files. The candidate builds from HEAD.
REFERENCE = "dfad40713219e0483ed21a7c7912c13e0d92c618"

def stage_reference(dest):
    dest.mkdir(parents=True, exist_ok=True)
    archive = subprocess.check_output(["git", "archive", REFERENCE, "native", "persist"])
    subprocess.run(["tar", "-xf", "-", "-C", dest], input=archive, check=True)
