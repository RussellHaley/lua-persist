"""Stop a private instrumented process at both sides of root publication."""
import os
from pathlib import Path
import subprocess
import tempfile
import shutil

runner=Path("build/crash-runner").resolve()
def phase(db, action, stop=None):
    env=dict(os.environ)
    if stop:
        env["LP_STOP_"+stop]="1"
    result=subprocess.run([runner,"spec/journal.lua","tree",db,action],env=env)
    expected={None:0,"PAGES":81,"ROOT":82}[stop]
    if result.returncode!=expected:
        raise RuntimeError((action,result.returncode,expected))

with tempfile.TemporaryDirectory() as tmp:
    db=Path(tmp)/"test"
    phase(db,"write","PAGES")
    phase(db,"write","ROOT")
    phase(db,"first","PAGES")
    phase(db,"first","ROOT")
    phase(db,"finish")
    phase(db,"empty")
    # Four accepted generations. Damage slot zero to simulate a torn last root.
    with db.open("r+b") as f:
        f.write(b"torn")
    # Generation three still holds the no-op acknowledgement.
    phase(db,"recover-noop")
    phase(db,"empty")
    print("PASS independent stops before and after commit, torn root and replay")
