#!/usr/bin/env python3
"""Replay the verified syntax bundle with the two LuaPersist SDK versions."""
import argparse
import importlib.util
from pathlib import Path

from advanced import verify_packed_fixtures


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--bundle",type=Path,required=True)
    parser.add_argument("--out",type=Path,required=True)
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
    module.run(args.out.resolve(),args.crypto,args.trials,list(module.PROFILES),bundle/"native")


if __name__=="__main__":
    main()
