"""Exercise LuaPersist's public Lua methods on fresh, isolated host fixtures."""
import argparse
import csv
import hashlib
import html
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

import security04

ROOT = Path(__file__).resolve().parents[1]
HOST = ROOT / "build/host"
# Include callable public objects. Private helpers, provider interfaces and
# native bindings have separate tests and are outside this entry-point count.
OBJECTS = {
    "init": {"P":"persist","DB":"db","C":"collection"},
    "query":{"Q":"query"}, "query/joins":{"J":"join"}, "query/sets":{"Set":"set"},
    "bulk":{"Builder":"write"}, "journal":{"DB":"db"},
    "observe":{"Sub":"subscription","DB":"db"},
    "index":{"M":"index"}, "maintenance":{"M":"maintenance"},
    "tuner":{"M":"tuner","T":"tuner"}, "compat":{"K":"legacy","DB":"db"},
    "access":{"owner":"protected","methods":"private"}, "secret":{"owner":"secret"},
}
FUNCTIONS = ("generation","upgrade","rebuild","migrate")
LAUNCH = """local hit={}
function __pq_hit(name) hit[name]=true end
local file=table.remove(arg,1)
arg[0]=file
dofile(file)
for name in pairs(hit) do print("API",name) end
print("CONFORMANCE_DONE")
"""


def instrument(folder):
    inventory = {}
    for module in [*OBJECTS, *FUNCTIONS]:
        path=folder/"persist"/(module+".lua")
        src=path.read_text()
        def register(name):
            inventory[name]=str(path.relative_to(folder))
            return ' __pq_hit("'+name+'") '
        def inject(m):
            prefix=OBJECTS[module].get(m[1])
            return m[0]+register(prefix+"."+m[2]) if prefix else m[0]
        if module in FUNCTIONS:
            src=re.sub(r"^return function\([^)]*\)",lambda m:m[0]+register("persist."+module),src,count=1,flags=re.M)
        else:
            src=re.sub(r"\bfunction\s+(\w+)[.:]([A-Za-z]\w*)\s*\([^)]*\)",inject,src)
        for key,name in {
            "observe":[("event.changes=function()","event.changes"),("disable=function()","reaction.disable")],
            "access":[("collection=function(_,name,opts)","private.collection"),
                      ("get=function(_,id)","private.get"),("getWithRevision=function(_,id)","private.getWithRevision"),
                      ("getMany=function(_,ids,opts)","private.getMany")],
        }.get(module,[]):
            assert key in src, key
            src=src.replace(key,key+register(name))
        if module=="query/joins":
            def joined_aliases(m):
                names=m[1].split(",")
                refs=m[2].split(",")
                assert len(names)==len(refs)
                return "\n".join(obj+"=function(...)"+register("join."+obj[2:])+
                                 "return "+ref+"(...) end" for obj,ref in zip(names,refs))
            src=re.sub(r'^(J\.\w+(?:,J\.\w+)+)=(Q\.\w+(?:,Q\.\w+)+)$',joined_aliases,src,flags=re.M)
        if module=="query":
            for names in re.findall(r'delegate\("persist\.query\.\w+",\{([^}]+)\}\)',src):
                for name in re.findall(r'"(\w+)"',names):
                    register("query."+name)
            src=src.replace('Q[name]=function(self,...)','Q[name]=function(self,...) __pq_hit("query."..name) ')
        if module=="bulk":
            for name in re.search(r'for _,name in ipairs\(\{([^}]+)\}\) do\s+Builder\[name\]',src)[1].split(","):
                register("write."+name.strip(' "'))
            src=src.replace('Builder[name]=function(self,...)','Builder[name]=function(self,...) __pq_hit("write."..name) ')
        # Only wrap aliases in this temporary copy. Each spelling gets its
        # own counter. The normal test run exercises unmodified Lua sources.
        if module=="query/sets":
            for name in re.search(r'for _,name in ipairs\(\{([^}]+)\}\) do\s+Set\[name\]',src)[1].split(","):
                register("set."+name.strip(' "'))
            src=src.replace('Set[name]=M[name]','Set[name]=function(...) __pq_hit("set."..name) return M[name](...) end')
        def alias(m):
            prefix=OBJECTS[module].get(m[1],"persist" if m[1]=="P" else None)
            if not prefix:
                return m[0]
            return m[1]+"."+m[2]+"=function(...)"+register(prefix+"."+m[2])+"return "+m[1]+"."+m[3]+"(...) end"
        src=re.sub(r'\b(\w+)\.([A-Za-z]\w*)=\1\.(\w+)\s*(?=\n|$)',alias,src)
        path.write_text(src)
    return inventory


def matrix(build):
    new="pquery-joins pquery-operations pquery-group-index pquery-set-index pquery-id-order pquery-writes pquery-conformance".split()
    if build!="regression":
        for layout in ("classic","binary"):
            for name in new:
                yield name,["tree","DB",layout,"key"]
        yield "retire",["DB","key"]
        yield "../ram32/check",["DB","key"]
        return
    for provider in "memory file tree mapped sqlite lmdb".split():
        for layout in ("classic","binary"):
            for name in ["contract","pquery","pquery-tuner","catalog05",*new]:
                yield name,[provider,"DB",layout]
        for name in "reactive rebuild bulk04 update04 pquery-planner pquery-windows ../run".split():
            yield name,[provider,"DB"]
        if provider!="memory":
            yield "maintenance",[provider,"DB"]
    for name in "tuner security secret retire compat04".split():
        yield name,[]
    yield "conformance-extra",["DB"]
    yield "../study/records",["memory","DB"]
    for name in ("index-callbacks","jobs","jobfast04"):
        yield name,["DB"]
    for name in ("index-check","index-rebuild","index-journal"):
        yield name,["tree","DB","binary"]
    yield "index-preflight",["tree","DB","direct"]


def write_report(out,inventory,records):
    rows=[]
    for name,source in sorted(inventory.items()):
        hits=[r for r in records if name in r["hits"] and r["pass"]]
        rows.append([name,source,len(hits),", ".join(sorted({r["test"] for r in hits})),
                     ", ".join(sorted({r["build"] for r in hits}))])
    out.mkdir(parents=True,exist_ok=True)
    fields=["Lua entry","Source","Passing cases","Evidence","Builds"]
    with (out/"api.csv").open("w",newline="") as f:
        w=csv.writer(f)
        w.writerow(fields)
        w.writerows(rows)
    (out/"runs.json").write_text(json.dumps(records,indent=2)+"\n")
    misses=[r[0] for r in rows if not r[2]]
    failed=[r for r in records if not r["pass"]]
    status=f"{len(rows)-len(misses)} of {len(rows)} entries reached · {len(records)-len(failed)} of {len(records)} cases passed"
    table="".join('<tr'+(' class="miss"' if not r[2] else '')+'>'+''.join('<td>'+html.escape(str(v))+'</td>' for v in r)+'</tr>' for r in rows)
    (out/"index.html").write_text("""<!doctype html><html lang=en><meta charset=utf-8>
<meta name=viewport content="width=device-width,initial-scale=1"><title>LuaPersist · API conformance</title>
<style>body{margin:4vw auto;width:92%;max-width:1440px;color:#102b3c;font:16px/1.5 system-ui}
h1{font-size:clamp(30px,4vw,50px);letter-spacing:-.04em;margin:0}p{max-width:74ch}
strong,a{color:#056853}input{font:inherit;padding:.65em;width:min(90%,32em);border:1px solid #769195;border-radius:6px}
div{overflow:auto;margin-top:1em;max-height:72vh}table{border-spacing:0;text-align:left;font-size:14px}
th,td{padding:.65em;vertical-align:top;border-bottom:1px solid #dee7e6}th{position:sticky;top:0;background:#133746;color:white}
td:first-child{font-family:monospace;font-weight:bold}tr:nth-child(even){background:#f5f9f8}tr.miss{background:#ffe7c8}</style>
<h1>LuaPersist 0.8.0</h1><strong>"""+status+"""</strong>
<p>Each row lists tests that entered the method directly or through another call. The runner instruments
a temporary Lua copy. A hit does not prove every branch or provider combination. Native entry points and
internal helpers are outside this inventory.</p>
<p><a href="api.csv">API inventory</a> · <a href="runs.json">Individual runs</a></p>
<input type=search aria-label="Filter entries" placeholder="Find a method, file, test or build">
<div><table><thead><tr>"""+''.join('<th>'+f+'</th>' for f in fields)+"""</tr></thead><tbody>"""+table+"""</tbody></table></div>
<script>document.querySelector('input').oninput=e=>{for(const row of document.querySelectorAll('tbody tr'))
row.hidden=!row.textContent.toLowerCase().includes(e.target.value.toLowerCase())}</script></html>""")
    print(status)
    if misses:
        print("Unreached:",", ".join(misses))
    if misses or failed:
        raise SystemExit(1)


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--out",type=Path,default=ROOT/"build/conformance")
    args=parser.parse_args()
    os.chdir(ROOT)
    records=[]
    env={k:v for k,v in os.environ.items() if not k.startswith("LUA_")}
    env.update(LUA_PATH="./?.lua;./?/init.lua",LUA_CPATH="./build/?.so")
    for build in ("regression","pool","pool-mbedtls"):
        with tempfile.TemporaryDirectory(dir=HOST) as tmp:
            folder=Path(tmp)
            for name in ("persist","spec"):
                shutil.copytree(ROOT/name,folder/name)
            (folder/"build").mkdir()
            lib=HOST/build/"lp_native.so"
            digest=hashlib.sha256(lib.read_bytes()).hexdigest()
            for file in (HOST/build).glob("*.so"):
                (folder/"build"/file.name).symlink_to(file)
            (folder/"launch.lua").write_text(LAUNCH)
            key=folder/"key"
            key.touch(mode=0o600)
            key.write_bytes(os.urandom(32))
            inventory=instrument(folder)
            cases=list(matrix(build))
            if build=="regression":
                security04.build(folder/"lab","mbedtls")
                cases.append(("security",["DB","lab"]))
            for test,params in cases:
                db="build/store-"+str(len(records))
                argv=[db if p=="DB" else p for p in params]
                script="spec/sdk/"+test+".lua"
                lab="lab" in params
                runtime=folder/"lab" if lab else "lua"
                case_env=dict(env,LP_TEST_FD="0",LUA_CPATH="") if lab else env
                if lab:
                    result=subprocess.run([runtime,"launch.lua",script,*argv],cwd=folder,env=case_env,
                                          input=os.urandom(96),capture_output=True,timeout=90)
                    result.stdout=result.stdout.decode(errors="replace")
                    result.stderr=result.stderr.decode(errors="replace")
                else:
                    result=subprocess.run([runtime,"launch.lua",script,*argv],cwd=folder,env=case_env,
                                      capture_output=True,text=True,errors="replace",timeout=90)
                hits=sorted(re.findall(r"^API\t([.\w]+)$",result.stdout,re.M))
                good=result.returncode==0 and result.stdout.endswith("CONFORMANCE_DONE\n")
                record={"test":test,"args":params,"build":"lab-mbedtls" if lab else build,"native_sha256":hashlib.sha256(runtime.read_bytes()).hexdigest() if lab else digest,"pass":good,"hits":hits}
                if not good:
                    record["error"]=result.stderr[-1600:]
                    print("FAIL",test,params,build,record["error"][:600],flush=True)
                records.append(record)
    # A removed method must not silently shrink the denominator.
    baseline=set((ROOT/"spec/sdk/api-080.txt").read_text().splitlines())
    for missing in sorted(baseline-inventory.keys()):
        inventory[missing]="Missing declaration"
    write_report(args.out,inventory,records)


if __name__=="__main__":
    main()
