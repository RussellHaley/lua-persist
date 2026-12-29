from pathlib import Path
import sys, shutil, tempfile
import pexpect

root=Path(__file__).resolve().parents[1]
binary=root/'build/native-sim/nuttx/nuttx'
def run(work, command, expect="PASS"):
    with pexpect.spawn(str(binary),cwd=str(work),encoding="utf8",timeout=180) as child:
        child.expect_exact("nsh> ")
        child.sendline("lp /data/spec/"+command)
        child.expect_exact("nsh> ")
        out=child.before.replace("\r","")
        print(out.strip(),flush=True)
        child.sendline("poweroff")
        child.expect(pexpect.EOF)
    if child.exitstatus!=0 or expect not in out:
        raise RuntimeError(command)
    return out

if __name__=="__main__":
    with tempfile.TemporaryDirectory() as tmp:
        work=Path(tmp)
        for folder in ("spec","persist"):
            shutil.copytree(root/folder,work/folder)
        for engine in sys.argv[1:] or ("tree","sqlite"):
            run(work,f"sdk/bulk04.lua {engine} /data/bulk-{engine}")
            run(work,f"sdk/compound-window.lua {engine} /data/compound-window-{engine}")
            run(work,f"sdk/id-plan.lua {engine} /data/primary-{engine} binary")
            run(work,f"sdk/update-id-plan.lua {engine} /data/update-plan-{engine} binary")
            run(work,f"sdk/native-batch.lua {engine} /data/native-batch-{engine}")
            run(work,f"sdk/update07.lua {engine} /data/patch-{engine}")
            run(work,f"sdk/update04.lua {engine} /data/update-{engine}")
            run(work,f"cost/layout.lua {engine} /data/dense-{engine}")
            run(work,f"cost/count.lua {engine} /data/count-{engine} binary")
            run(work,f"sdk/contract.lua {engine} /data/sdk-{engine} binary")
            run(work,f"sdk/index-rebuild.lua {engine} /data/index-{engine} binary")
            run(work,f"sdk/index-check.lua {engine} /data/index-check-{engine} binary")
            if engine=="tree":
                for location in ("database","alternating"):
                    run(work,f"sdk/index-package.lua /data/index-package-{location} - {location}")
            run(work,f"run.lua {engine} /data/{engine}")
            run(work,f"footprint/check.lua {engine} /data/features-{engine}")
            if engine=="tree": run(work,"reclaim/check.lua tree /data/reclaim")
            if engine=="tree": run(work,"footprint/space.lua tree /data/space")
            run(work,f"memory/check.lua {engine} /data/memory-{engine}")
            run(work,f"lookup/check.lua {engine} /data/lookup-{engine}")
            run(work,f"run.lua {engine} /data/{engine} reopen")
            run(work,f"model.lua {engine} /data/model-{engine} 200")
            run(work,f"limits.lua {engine} /data/limits-{engine}")
            for phase in ("write","version","fail","first","finish","empty"):
                run(work,f"journal.lua {engine} /data/jobs-{engine} {phase}")
