#!/usr/bin/env python3
"""Syntax-check the manual and run every implemented example on its stated SDK."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from advanced import ROOT, digest, source_rows, verify_packed_fixtures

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
# Check the actual returned rows and mutations on a new fixture per snippet.
for current,baseline in [(7,6),(9,8),(11,10),(13,12),(14,12),(16,15),(18,17),
                         (20,19),(23,22),(32,15),(33,17)]:
    CLASSIC[current]=CLASSIC[baseline]
CLASSIC[21]='assert(unreadBytes==54 and table.concat(uniqueSenders,",")=="42,43,44,45,99")'
CLASSIC[34]='assert(groups[42]==2 and groups[43]==1 and groups[44]==1 and groups[99]==1 and groups[45]==nil)'


CLASSIC[38]='assert(#inbox==4 and inbox[1].id==102 and inbox[1].from=="Noor" and inbox[2].id==101 and inbox[3].id==104 and inbox[4].id==108 and inbox[4].account==1)'
CLASSIC[39]='assert(#groups[42]==2 and firstTime==40 and lastTime==100 and allHaveText and total==54)'
CLASSIC[40]='assert(table.concat(either,",")=="42,43,44,45,99" and table.concat(both,",")=="42,45" and table.concat(onlyMessages,",")=="43,44,99")'
CLASSIC[41]='assert(changed==1 and messages:get(105).priority=="review" and messages:get(104).priority=="normal")'


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--manual",type=Path,required=True)
    parser.add_argument("--bundle",type=Path,required=True)
    parser.add_argument("--out",type=Path,required=True)
    parser.add_argument("--candidate",type=Path,help="override only the 0.8 SDK")
    parser.add_argument("--native",type=Path,default=ROOT/"build/host/pool-mbedtls")
    args=parser.parse_args()
    bundle=args.bundle.resolve()
    verify_packed_fixtures(bundle)
    matches=list(re.finditer(r"^\x60{3}lua\n(.*?)^\x60{3}$",args.manual.read_text(),re.S|re.M))
    blocks=[m[1] for m in matches]
    if len(blocks)!=42:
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
            version="0.7" if i in OLD else "0.8"
            sdk=(args.candidate or ROOT).resolve() if version=="0.8" else bundle/"sdk"/version
            lib=args.native.resolve() if version=="0.8" else bundle/"native/mbedtls"
            env={**{k:v for k,v in os.environ.items() if not k.startswith(("LUA_PATH","LUA_CPATH","LUA_INIT"))},"LUA_PATH":f"{sdk}/?.lua;{sdk}/?/init.lua","LUA_CPATH":str(lib/"?.so")}
            if i==0:
                content=blocks[1].replace('persist.open()','persist.open("mail.db", {provider="file"})',1)
                content+="\ndb:close()\n"+block+"\nassert(messages:get(101).id==101)\ndb:close()"
            elif i==1:
                content=block+"\nassert(messages:get(101).id==101)\ndb:close()"
            elif i in CLASSIC:
                if i==34:
                    block="local groups={}\nlocal function print(k,v) assert(groups[k]==nil) groups[k]=v end\n"+block
                content=blocks[1]+"\n"+block+"\n"+CLASSIC[i]+"\ndb:close()"
            else:
                content=("" if i==26 else blocks[26]+"\n")+block+"\n"+saved[i]
                if i!=31: content+="\ndb:close()"
            proc=subprocess.run(["lua","-"],input=content,text=True,cwd=folder,env=env,capture_output=True)
            if proc.returncode:
                raise RuntimeError(f"block {i+1} on {version}: {proc.stderr}")
            results.append({"block":i+1,"line":args.manual.read_text()[:matches[i].start()].count("\n")+1,
                            "sdk":version,"result":"runtime pass","binding_sha256":digest(lib/"lp_native.so"),
                            "example_sha256":hashlib.sha256(matches[i][1].encode()).hexdigest()})
    verify_packed_fixtures(bundle)
    args.out.parent.mkdir(exist_ok=True,parents=True)
    args.out.write_text(json.dumps(results,indent=2)+"\n")
    print(f"PASS {len(results)} manual examples at runtime")


if __name__=="__main__":
    main()
