"""Fail on a 512 KiB allocation failure, an order mismatch or a rollback error."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from advanced import HERE, source_rows, verify_packed_fixtures

sys.path.insert(0, str(HERE / "diversity"))
from fixture import NATIVE, env, verify
from pressure import LIMIT, chunks
from run import compile_tools, invoke


def expected(folder):
    contacts = {int(i) for i, city in source_rows(folder, "contacts") if city == "Common"}
    accounts = {int(i) for i, enabled in source_rows(folder, "accounts") if int(enabled)}
    hits = [(int(stamp), int(i)) for i, contact, account, stamp, unread, _ in source_rows(folder, "messages")
            if int(unread) and int(contact) in contacts and int(account) in accounts]
    result = {}
    for op, sequence in (("each", hits), ("ordered", sorted(hits, reverse=True))):
        checksum = 0
        for _, i in sequence:
            checksum = (checksum * 257 + i) % 7000001
        result[op] = (len(sequence), checksum)
    result["stream"] = result["each"]
    return result


def large(root, tools, bundle, arm, op, answer):
    with tempfile.TemporaryDirectory() as td:
        store = Path(td)
        shutil.copyfile(bundle / "datasets/high-cardinality/snapshot.db", store / "db")
        key = store / "fixture.key"
        shutil.copyfile(bundle / "datasets/synthetic.key", key)
        key.chmod(0o600)
        e = env(arm, root)
        e["PQ_LUA_LIMIT"] = str(LIMIT)
        output = subprocess.check_output([tools / "meter", HERE / "large-results.lua",
                                          store / "db", key, op], env=e, text=True)
    rows = [list(map(int, line.split("\t")[1].split(","))) for line in output.splitlines()
            if line.startswith("probe\t")]
    if len(rows) != 2:
        raise ValueError(output)
    for phase, row in enumerate(rows, 1):
        if (len(row) != 13 or row[0] != phase or tuple(row[1:3]) != answer or
                not 0 < row[6] <= 4096 or not 0 < row[11] <= LIMIT):
            raise ValueError((arm, op, answer, row))
        print("PASS", arm, op, "request", phase, "items", row[1], "Lua peak", row[11])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", required=True, type=Path)
    parser.add_argument("--fixtures", required=True, type=Path)
    args = parser.parse_args()
    verify_packed_fixtures(args.bundle)
    answers = expected(args.bundle / "datasets/high-cardinality")
    inventory = args.fixtures.resolve() / "inventory/10000"
    meta = verify(inventory)
    op = "update_many_related_rollback"
    case = json.loads((inventory / "cases.json").read_text())[op]
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        compile_tools(tmp)
        root, _ = chunks(tmp, None, False)
        for arm in NATIVE:
            for name, answer in answers.items():
                large(root, tmp, args.bundle, arm, name, answer)
            rows, _, _ = invoke(inventory, meta, op, case, arm, 1, tmp, LIMIT, root)
            print("PASS", arm, op, "Lua peak", rows[0]["peak_B"])
    verify_packed_fixtures(args.bundle)
    verify(inventory)


if __name__ == "__main__":
    main()
