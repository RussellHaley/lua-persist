"""Exercise the portable core in the existing NuttX simulator."""
from pathlib import Path
import os
import shutil
import tempfile
import pexpect

root = Path(__file__).resolve().parents[1]
binary = Path(os.getenv("NUTTX_SIM", Path.home() / "feature-phone/software/nuttx/nuttx")).resolve()
cases = [
    ("faults.lua /data/damage", "PASS faults"),
    ("run.lua memory /data/storage", "PASS LuaPersist memory"),
    ("model.lua memory /data/model 200", "PASS model memory 1000 edits"),
    ("run.lua file /data/storage", "PASS LuaPersist file"),
    ("run.lua file /data/storage reopen", "PASS restart file"),
]
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    for folder in ("spec", "persist"):
        shutil.copytree(root / folder, work / folder)
    for command, expected in cases:
        with pexpect.spawn(str(binary), cwd=tmp, encoding="utf8", timeout=60) as child:
            child.expect_exact("nsh> ")
            child.sendline("lua /data/spec/" + command)
            child.expect_exact("nsh> ")
            out = child.before.replace("\r","")
            print(out.strip())
            child.sendline("poweroff")
            child.expect(pexpect.EOF)
        if child.exitstatus != 0 or expected not in out:
            raise RuntimeError(f"Failed {command}")
