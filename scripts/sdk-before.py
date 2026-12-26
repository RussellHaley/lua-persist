"""Reconstruct the pre-candidate Lua layer in an isolated directory."""
from pathlib import Path
import shutil,subprocess,tempfile
out=Path("build/sdk")
out.mkdir(parents=True,exist_ok=True)
with tempfile.TemporaryDirectory(dir=out) as td:
    for name in ("persist","native"):
        shutil.copytree(name,Path(td)/name)
    subprocess.run(["patch","-s","-p1","-i",Path("spec/sdk/before.patch").resolve()],cwd=td,check=True)
    for file in ("ranges.lua","rebuild.lua","counts.lua","failure.lua","policy.lua","generation.lua"):
        (Path(td)/"persist"/file).unlink()
    shutil.copytree(td,out/"before",dirs_exist_ok=True)
