#!/usr/bin/env python3
"""Syntax-check the manual and run every implemented example on its stated SDK."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from advanced import source_rows

CLASSIC = {
    2:'assert(latest[1].id==102 and latest[2].id==101 and latest[3].id==108 and #latest==3)',
    3:'assert(latest[1].id==102 and latest[2].id==101 and latest[3].id==108 and #latest==3)',
    4:'assert(table.concat(caughtUp,",")=="45")', 5:'assert(table.concat(caughtUp,",")=="45")',
    6:'assert(#namedMessages==6 and namedMessages[1].contact=="Ada")',
    8:'assert(#history==8 and history[5].contact=="Unknown contact")',
    10:'assert(#assignments==4 and assignments[1].accountId==1)',
    12:'assert(changed==3 and messages:get(101).priority=="high" and messages:get(103).priority~="high")',
    15:'assert(deleted==1 and not messages:get(106))',
    17:'assert(inserted==4 and welcomeMessages:get(42).contactId==42)',
    19:'assert(unreadByContact[42]==2 and unreadByContact[99]==1)',
    22:'assert(table.concat(stillToCall,",")=="43,44,45")',
    24:'assert(#page.rows==3 and page.rows[1].id==102 and page.rows[3].id==108)',
    25:'assert(#page.rows==3 and page.rows[1].id==102 and page.rows[3].id==108)',
    35:'assert(table.concat(dangling,",")=="105")',
}
OLD={0,1,2,4,6,8,10,12,15,17,19,22,24,27,29,36,37}
PROPOSED={7,9,11,13,14,16,18,20,21,23,32,33,34}


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--manual",type=Path,required=True)
    parser.add_argument("--bundle",type=Path,required=True)
    parser.add_argument("--out",type=Path,required=True)
    args=parser.parse_args()
    bundle=args.bundle.resolve()
    matches=list(re.finditer(r"^\x60{3}lua\n(.*?)^\x60{3}$",args.manual.read_text(),re.S|re.M))
    blocks=[m[1] for m in matches]
    if len(blocks)!=38:
        parser.error("manual changed; review the example assertions before assigning versions")
    source=bundle/"datasets/skewed"
    contacts={int(i):city for i,city in source_rows(source,"contacts")}
    accounts={int(i) for i,enabled in source_rows(source,"accounts") if enabled=="1"}
    messages=[tuple(map(int,row[:5])) for row in source_rows(source,"messages")]
    seen={row[1] for row in messages}
    unread={row[1] for row in messages if row[4]}
    caught=",".join(str(i) for i in sorted(contacts.keys() & (seen-unread)))
    newest=sorted(messages,key=lambda r:(r[3],r[0]),reverse=True)
    latest=",".join(str(i) for i,c,a,_,u in newest if u and contacts.get(c)=="Common" and a in accounts)
    latest=",".join(latest.split(",")[:20])
    rare=",".join(str(i) for i,c,_,_,u in newest[:256] if u and contacts.get(c)=="Rare")
    rare=",".join(rare.split(",")[:20])
    saved={
        26:"assert(messages:get(1).id==1)",
        27:'local ids={}; for i,r in ipairs(latest) do ids[i]=r.id end; assert(table.concat(ids,",")=="'+latest+'")',
        28:'local ids={}; for i,r in ipairs(latest) do ids[i]=r.id end; assert(table.concat(ids,",")=="'+latest+'")',
        29:'assert(table.concat(caughtUp,",")=="'+caught+'")',
        30:'assert(table.concat(ids,",")=="'+caught+'")',
        31:'assert(matches=='+str(sum(u and contacts.get(c)=="Rare" for _,c,_,_,u in messages))+')',
        36:'assert(table.concat(latest,",")=="'+rare+'")',
        37:'assert(table.concat(ids,",")=="'+caught+'")',
    }
    results=[]
    with tempfile.TemporaryDirectory(prefix="pquery-manual-") as workspace:
        folder=Path(workspace)
        fixture=folder/"datasets/skewed"
        fixture.mkdir(parents=True)
        shutil.copyfile(source/"snapshot.db",fixture/"snapshot.db")
        synthetic_key=fixture.parent/"synthetic.key"
        shutil.copyfile(bundle/"datasets/synthetic.key",synthetic_key)
        synthetic_key.chmod(0o600)
        for i,block in enumerate(blocks):
            subprocess.run(["luac","-p","-"],input=block,text=True,check=True)
            if i in PROPOSED:
                results.append({"block":i+1,"line":args.manual.read_text()[:matches[i].start()].count("\n")+1,
                                "result":"syntax only; proposed"})
                continue
            version="0.7" if i in OLD else "0.8"
            sdk=bundle/"sdk"/version
            env={**os.environ,"LUA_PATH":f"{sdk}/?.lua;{sdk}/?/init.lua","LUA_CPATH":str(bundle/"native/mbedtls/?.so")}
            if i==0:
                content=blocks[1].replace('persist.open()','persist.open("mail.db", {provider="file"})',1)
                content+="\ndb:close()\n"+block+"\nassert(messages:get(101).id==101)\ndb:close()"
            elif i==1:
                content=block+"\nassert(messages:get(101).id==101)\ndb:close()"
            elif i in CLASSIC:
                content=blocks[1]+"\n"+block+"\n"+CLASSIC[i]+"\ndb:close()"
            else:
                content=("" if i==26 else blocks[26]+"\n")+block+"\n"+saved[i]
                if i!=31: content+="\ndb:close()"
            proc=subprocess.run(["lua","-"],input=content,text=True,cwd=folder,env=env,capture_output=True)
            if proc.returncode:
                raise RuntimeError(f"block {i+1} on {version}: {proc.stderr}")
            results.append({"block":i+1,"line":args.manual.read_text()[:matches[i].start()].count("\n")+1,
                            "sdk":version,"result":"runtime pass"})
    args.out.write_text(json.dumps(results,indent=2)+"\n")
    print(f"runtime: {len(results)-len(PROPOSED)}; proposed syntax-only: {len(PROPOSED)}")


if __name__=="__main__":
    main()
