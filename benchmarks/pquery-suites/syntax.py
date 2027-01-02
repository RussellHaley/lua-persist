#!/usr/bin/env python3
"""Replay the verified syntax bundle with the two LuaPersist SDK versions."""
import argparse
import importlib.util
import json
import os
import re
from pathlib import Path

from advanced import ROOT, digest, verify_packed_fixtures


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--bundle",type=Path,required=True)
    parser.add_argument("--out",type=Path,required=True)
    select=parser.add_mutually_exclusive_group()
    select.add_argument("--candidate",type=Path,help="SDK source for pq only (default: this checkout)")
    select.add_argument("--archive",action="store_true",help="replay bundled 0.8 SDK and native modules")
    parser.add_argument("--native-root",type=Path,default=ROOT/"build/host")
    parser.add_argument("--trials",type=int,default=11)
    parser.add_argument("--crypto",nargs="+",choices=("mbedtls","openssl"),default=["mbedtls"])
    args=parser.parse_args()
    if args.trials<1:
        parser.error("trials must be positive")
    bundle=args.bundle.resolve()
    verify_packed_fixtures(bundle)
    spec=importlib.util.spec_from_file_location("saved_syntax_suite",bundle/"run.py")
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    roots={"0.7":bundle/"sdk/0.7", "0.8":(bundle/"sdk/0.8" if args.archive else args.candidate or ROOT).resolve()}
    for root in roots.values():
        for file in ("init.lua","query.lua"):
            if not (root/"persist"/file).is_file():
                parser.error(f"missing persist/{file} in {root}")
    # The archived driver chooses 0.8 only for pq. Keep its verified cases,
    # rotations, result oracles and the two release paths unchanged.
    def binding(engine):
        if args.archive:return bundle/"native"/engine
        return args.native_root.resolve()/("pool-mbedtls" if engine=="mbedtls" else "pool")
    used=set()
    def environment(method,library):
        root=roots[method]
        used.add(method)
        if method=="0.8":library=binding(library.name)
        env={k:v for k,v in os.environ.items()
             if not re.fullmatch(r"LUA_(PATH|CPATH|INIT)(_[0-9]+_[0-9]+)?",k)}
        env.update(LUA_PATH=f"{root}/?.lua;{root}/?/init.lua",LUA_CPATH=str(library/"?.so"))
        return env
    module.environment=environment
    def sources():
        return {
            "sdk_sha256":{name:{str(f.relative_to(root)):digest(f)
                for f in sorted((root/"persist").rglob("*.lua"))} for name,root in roots.items()},
            "candidate_native_sha256":{e:digest(binding(e)/"lp_native.so") for e in args.crypto},
            "native_sha256":{e:digest(bundle/"native"/e/"lp_native.so") for e in args.crypto},
            "driver_sha256":{f.name:digest(f) for f in [Path(__file__),bundle/"run.py",
                bundle/"cases.tsv",bundle/"workloads.lua"]}}
    before=sources()
    out=args.out.resolve()
    module.run(out,args.crypto,args.trials,list(module.PROFILES),bundle/"native")
    verify_packed_fixtures(bundle)
    if used!=set(roots) or sources()!=before:
        raise ValueError("SDK selection or source integrity check failed")
    (out/"selection.json").write_text(json.dumps(dict(before,
        pq="archive" if args.archive else "candidate",lp07="0.7",plain_lua="0.7"),
        indent=2)+"\n")


if __name__=="__main__":
    main()
