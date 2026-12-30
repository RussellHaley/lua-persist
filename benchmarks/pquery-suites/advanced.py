#!/usr/bin/env python3
"""Run the same advanced query results through encrypted PQuery and native C/SQLite."""
import argparse
import csv
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import shutil
import sqlite3
import statistics
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
DATASETS = ("mixed", "skewed", "high-cardinality")
SCHEMA = """
PRAGMA page_size=4096;
CREATE TABLE contacts(id INTEGER PRIMARY KEY, city TEXT NOT NULL);
CREATE TABLE accounts(id INTEGER PRIMARY KEY, enabled INTEGER NOT NULL);
CREATE TABLE messages(id INTEGER PRIMARY KEY, contactId INTEGER NOT NULL, accountId INTEGER NOT NULL,
                      timestamp INTEGER NOT NULL, unread INTEGER NOT NULL, body BLOB NOT NULL);
CREATE INDEX city ON contacts(city);
CREATE INDEX timestamp ON messages(timestamp);
CREATE INDEX contactId ON messages(contactId);
CREATE INDEX unread ON messages(unread);
CREATE INDEX contactUnread ON messages(contactId,unread);
"""


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1048576), b""):
            sha.update(chunk)
    return sha.hexdigest()


def source_rows(dataset, kind):
    with (dataset/f"{kind}.tsv").open() as stream:
        yield from csv.reader(stream, delimiter="\t")


def verify_packed_fixtures(bundle):
    for row in (bundle/"results/full/input-sha256.txt").read_text().splitlines():
        checksum, relative = row.split("  ", 1)
        path = bundle/relative
        if digest(path) != checksum:
            raise ValueError(f"fixture hash mismatch: {path}")


def prepare(bundle, destination):
    verify_packed_fixtures(bundle)
    destination.mkdir(parents=True, exist_ok=False)
    manifest={"schema":hashlib.sha256(SCHEMA.encode()).hexdigest(),"sqlite_seed":sqlite3.sqlite_version,"fixtures":{}}
    for name in DATASETS:
        dataset=bundle/"datasets"/name
        path=destination/(name+".sqlite")
        db=sqlite3.connect(str(path))
        try:
            db.executescript(SCHEMA)
            db.executemany("INSERT INTO contacts VALUES(?,?)",source_rows(dataset,"contacts"))
            db.executemany("INSERT INTO accounts VALUES(?,?)",source_rows(dataset,"accounts"))
            db.executemany("INSERT INTO messages VALUES(?,?,?,?,?,?)",
                (tuple(row[:5])+(row[5].encode(),) for row in source_rows(dataset,"messages")))
            db.commit()
            for table, order in (("accounts","id"),("contacts","id"),("messages","id")):
                with (dataset/f"{table}.tsv").open() as stream:
                    loaded=("\t".join(value.decode() if isinstance(value,bytes) else str(value)
                        for value in row)+"\n" for row in db.execute(f"SELECT * FROM {table} ORDER BY {order}"))
                    from itertools import zip_longest
                    if any(expected!=actual for expected,actual in zip_longest(stream,loaded)):
                        raise ValueError(f"SQLite fixture verification failed: {name}/{table}")
            assert db.execute("PRAGMA integrity_check").fetchone()==("ok",)
            db.execute("ANALYZE")
            db.commit()
        finally:
            db.close()
        manifest["fixtures"][name]={"sqlite":digest(path),"pquery":digest(dataset/"snapshot.db")}
    (destination/"sqlite-schema.sql").write_text(SCHEMA)
    (destination/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")


EXTRA = ("joined_inbox","left_history","cross_accounts","unread_groups","senders_without_unread")


def cases(path, extended=False):
    contacts={int(i):city for i,city in source_rows(path,"contacts")}
    accounts={int(i):bool(int(enabled)) for i,enabled in source_rows(path,"accounts")}
    messages=[tuple(map(int,row[:5])) for row in source_rows(path,"messages")]
    newest=sorted(messages,key=lambda row:(row[3],row[0]),reverse=True)
    max_stamp=newest[0][3]
    has_message={row[1] for row in messages}
    has_unread={row[1] for row in messages if row[4]}
    def eligible(row,city):
        return row[4] and contacts.get(row[1])==city and accounts[row[2]]
    recent_window=max_stamp-max_stamp//4
    for city in ("Common","Rare","Absent"):
        for op in ("screen","window"):
            ids=[row[0] for row in newest if recent_window<=row[3]<=max_stamp and eligible(row,city)]
            yield f"{op}_{city.lower()}",op,city,recent_window,max_stamp,"warm",ids[:20] if op=="screen" else ids
    yield "screen_common_reopened","screen","Common",recent_window,max_stamp,"reopen",[
        row[0] for row in newest if recent_window<=row[3]<=max_stamp and eligible(row,"Common")][:20]
    yield "three_collection_count","count","Common",0,max_stamp,"warm",sum(bool(eligible(row,"Common")) for row in messages)
    yield "reverse_absence","caught_up","Common",0,max_stamp,"warm",[
        i for i in contacts if i in has_message and i not in has_unread]
    yield "dangling_references","orphans","Common",0,max_stamp,"warm",[
        row[0] for row in messages if row[1] not in contacts]
    if extended:
        # Flatten tuples in row order for exact comparison, including unmatched left rows.
        def vector(rows):
            from itertools import islice
            return [v for row in islice(rows,20) for v in row]
        from collections import Counter
        counts=Counter(r[1] for r in messages if r[4])
        extra={
            "joined_inbox": vector(r[:3] for r in newest if eligible(r,"Common")),
            "left_history": vector((r[0],r[1] if contacts.get(r[1])=="Rare" else 0) for r in newest),
            "cross_accounts": vector((i,j) for i in sorted(contacts) if contacts[i]=="Common"
                                      for j in sorted(accounts) if accounts[j]),
            "unread_groups": vector((i,counts[i]) for i in sorted(counts)),
            "senders_without_unread": sorted(has_message-has_unread)[:20],
        }
        for op in EXTRA:
            yield op,op,"Common",0,max_stamp,"warm",extra[op]
    contacts[1]="Common"
    accounts[1]=False
    yield "count_after_rollback_commit_reopen","after_write","Common",0,max_stamp,"warm",sum(
        bool(eligible(row,"Common")) for row in messages if row[0]!=1)


def verify_result(line, wanted, label):
    tag, elapsed, kind, result=line.split("\t")
    expected_kind, expected_value=wanted
    if (tag,kind,result)!=("result",expected_kind,expected_value):
        raise ValueError(f"result mismatch: {label}; expected {expected_kind} {expected_value[:80]!r}, "
                         f"got {kind} {result[:80]!r}")
    return int(elapsed)


def provenance(args):
    roots={"pquery":args.sdk, "bitmap":args.bitmap}
    if args.control:
        roots={"control":args.control,"candidate":args.candidate}
    return {
        "lua_cap_bytes":os.getenv("PQ_LUA_LIMIT"),"only":args.only,
        "platform":platform.platform(),"trials":args.trials,"extended":args.extended,
        "control_native_sha256":digest((args.control_native or args.native)/"lp_native.so") if args.control else None,
        "native_sha256":digest(args.native/"lp_native.so"),"lua_runner_sha256":digest(args.lua_runner),
        "source_sha256":{name:digest(HERE/name) for name in ("advanced.py","advanced.c","advanced.lua")},
        "sdk_sha256":{name:{str(f.relative_to(root)):digest(f) for f in sorted((root/"persist").rglob("*.lua"))}
                      for name,root in roots.items() if root},
    }


def run(args):
    verify_packed_fixtures(args.bundle)
    source_hashes=json.loads((args.sqlite/"manifest.json").read_text())
    assert source_hashes["schema"]==hashlib.sha256(SCHEMA.encode()).hexdigest()
    for name in args.datasets:
        files=source_hashes["fixtures"][name]
        assert digest(args.sqlite/(name+".sqlite"))==files["sqlite"]
        assert digest(args.bundle/"datasets"/name/"snapshot.db")==files["pquery"]
    before=provenance(args)
    args.out.mkdir(parents=True,exist_ok=False)
    sqlite_runner=args.out/"advanced-sqlite"
    flags=subprocess.check_output(["pkg-config","--cflags","--libs","sqlite3"],text=True).split()
    subprocess.run([os.environ.get("CC","cc"),"-O2","-Wall","-Wextra","-Werror",str(HERE/"advanced.c"),
                    *flags,"-o",str(sqlite_runner)],check=True)
    with (args.out/"samples.csv").open("w",newline="") as raw, (args.out/"summary.csv").open("w",newline="") as summary, (
         args.out/"counters.jsonl").open("w") as counters, (args.out/"oracle.csv").open("w",newline="") as oracle:
        sample_writer, summary_writer, oracle_writer=map(csv.writer,(raw,summary,oracle))
        labels=["dataset","case","method","access"]
        sample_writer.writerow(labels+["trial","elapsed_ns"])
        summary_writer.writerow(labels+["samples","median_ns","p95_ns","requests_per_second","rss_peak_bytes",
            "lua_peak_bytes","sqlite_heap_peak_bytes","native_owner_peak_bytes","result_items","result_sha256"])
        oracle_writer.writerow(["dataset","case","kind","result_items","result_sha256"])
        for dataset in args.datasets:
            for index,(name,op,city,lo,hi,access,expected) in enumerate(cases(args.bundle/"datasets"/dataset,args.extended)):
                if args.only and name not in args.only:
                    continue
                result_items=len(expected) if isinstance(expected,list) else expected
                kind,serialized=("ids",",".join(map(str,expected))) if isinstance(expected,list) else ("count",str(expected))
                checksum=hashlib.sha256(serialized.encode()).hexdigest()
                oracle_writer.writerow([dataset,name,kind,result_items,checksum])
                engines=["pquery","sqlite-c"]
                if op in ("count","after_write") and args.bitmap:
                    engines.append("pquery-bitmap")
                if args.control:
                    engines=["control","candidate","sqlite-c"]
                if index%2:
                    engines.reverse()
                for method in engines:
                    with tempfile.TemporaryDirectory(prefix="pq-advanced-") as temp:
                        database=Path(temp)/"trial.db"
                        params=[op,city,str(lo),str(hi),str(args.trials),access]
                        if method=="sqlite-c":
                            shutil.copyfile(args.sqlite/(dataset+".sqlite"),database)
                            cmd=[str(sqlite_runner),str(database),*params]
                            env=os.environ
                        else:
                            shutil.copyfile(args.bundle/"datasets"/dataset/"snapshot.db",database)
                            key=Path(temp)/"synthetic.key"
                            shutil.copyfile(args.bundle/"datasets/synthetic.key",key)
                            key.chmod(0o600)
                            sdk=args.bitmap if method=="pquery-bitmap" else args.sdk
                            if args.control:
                                sdk=args.control if method=="control" else args.candidate
                            native=args.control_native if method=="control" and args.control_native else args.native
                            env={**{k:v for k,v in os.environ.items() if not k.startswith("LUA_")},
                                 "LUA_PATH":f"{sdk}/?.lua;{sdk}/?/init.lua",
                                 "LUA_CPATH":str(native/"?.so")}
                            cmd=[str(args.lua_runner),str(HERE/"advanced.lua"),str(database),str(key),*params]
                        output=subprocess.check_output(cmd,env=env,cwd=ROOT,text=True).splitlines()
                    timings=[verify_result(line,(kind,serialized),(dataset,name,method))
                             for line in output if line.startswith("result\t")]
                    assert len(timings)==args.trials+1 and timings.pop(0)==0
                    label=[dataset,name,method,access]
                    sample_writer.writerows(label+[i,v] for i,v in enumerate(timings,1))
                    extras={row.split("\t")[0]:row.split("\t")[1:] for row in output if "\t" in row and not row.startswith("result\t")}
                    if method!="sqlite-c" and extras.pop("observed",None)!=[serialized]:
                        raise ValueError(f"instrumented result mismatch: {label}")
                    mem=next(row.split(",")[1:] for row in output if row.startswith("MEM,"))
                    median=statistics.median(timings)
                    summary_writer.writerow(label+[len(timings),median,sorted(timings)[math.ceil(.95*len(timings))-1],
                        1e9/median,*mem[:3],extras.get("native",[""])[0],result_items,checksum])
                    counters.write(json.dumps(dict(dataset=dataset,case=name,method=method,extras=extras))+"\n")
                    print(dataset,name,method,"verified",flush=True)
                    for f in (raw,summary,counters,oracle): f.flush()
    assert before==provenance(args), "SDK or benchmark changed during the run"
    (args.out/"environment.json").write_text(json.dumps({
        **before,"fixtures":source_hashes,
        "sqlite_runner_sha256":digest(sqlite_runner),
        "sqlite_flags":flags,"sqlite_seed_version":sqlite3.sqlite_version,
        "reopened_scope":"connection reopen; OS cache uncontrolled",
    },indent=2)+"\n")



def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--bundle",type=Path,required=True)
    parser.add_argument("--sqlite",type=Path,required=True)
    parser.add_argument("--out",type=Path)
    parser.add_argument("--prepare",action="store_true")
    parser.add_argument("--trials",type=int,default=21)
    parser.add_argument("--datasets",nargs="+",choices=DATASETS,default=DATASETS)
    parser.add_argument("--native",type=Path,default=ROOT/"build/host/pool-mbedtls")
    parser.add_argument("--lua-runner",type=Path,default=ROOT/"build/host/runner")
    parser.add_argument("--sdk",type=Path,help="source for the single PQuery arm, default this checkout")
    parser.add_argument("--bitmap",type=Path)
    parser.add_argument("--control",type=Path,help="compare two complete SDKs against prepared SQLite")
    parser.add_argument("--candidate",type=Path)
    parser.add_argument("--control-native",type=Path,help="native module directory used only by --control")
    parser.add_argument("--extended", action="store_true",help="also compare projecting joins, grouping and sets")
    parser.add_argument("--only",nargs="+",choices=[f"{op}_{city}" for op in ("screen","window")
        for city in ("common","rare","absent")]+["screen_common_reopened","three_collection_count",
        "reverse_absence","dangling_references","count_after_rollback_commit_reopen"]+list(EXTRA))
    args=parser.parse_args()
    if args.control_native and not args.control: parser.error("--control-native requires --control")
    if args.only and set(args.only).intersection(EXTRA): args.extended=True
    if args.extended and args.bitmap: parser.error("historical bitmap SDK lacks projecting joins")
    if bool(args.control)!=bool(args.candidate) or (args.control and args.bitmap):
        parser.error("supply --control with --candidate and without --bitmap")
    for key,value in vars(args).items():
        if isinstance(value,Path): setattr(args,key,value.resolve())
    # Historical bitmap comparisons used the original bundled control.
    if args.control and args.sdk:parser.error("use either --sdk or --control and --candidate")
    args.sdk=args.sdk or (args.bundle/"sdk/0.8" if args.bitmap else ROOT)
    if args.prepare:
        prepare(args.bundle,args.sqlite)
    if args.out:
        if args.trials<1: parser.error("trials must be positive")
        run(args)
    elif not args.prepare:
        parser.error("supply --prepare or --out")

if __name__=="__main__":
    main()
