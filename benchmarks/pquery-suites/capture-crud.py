#!/usr/bin/env python3
"""Archive historical CRUD outputs without changing their driver or fixture contract."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import shutil


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--source",type=Path,required=True)
    parser.add_argument("--out",type=Path,required=True)
    args=parser.parse_args()
    args.out.mkdir(parents=True,exist_ok=False)
    for name,expected in (("quick",240),("full",3840)):
        source=args.source/name
        trial_file=source/"trials.csv"
        manifest=json.loads((source/"environment.json").read_text())
        assert hashlib.sha256(trial_file.read_bytes()).hexdigest()==manifest["sha256"]
        assert hashlib.sha256((source/"bodies").read_bytes()).hexdigest()==manifest["fixture"]
        with trial_file.open() as stream:
            assert sum(1 for _ in csv.DictReader(stream))==expected
        target=args.out/name
        target.mkdir()
        for file in ("trials.csv","environment.json","bodies"):
            shutil.copy2(source/file,target/file)


if __name__=="__main__":
    main()
