#!/usr/bin/env python3
"""Validate the three completed matrices and render a compact cross-suite report."""
import argparse
import csv
import math
from pathlib import Path
import statistics
from collections import defaultdict
from decimal import Decimal


def rows(path):
    with path.open() as file:
        return list(csv.DictReader(file))


def validate_timings(summary, samples, keys, value, count, median, p95):
    grouped=defaultdict(list)
    for row in samples:
        grouped[tuple(row[k] for k in keys)].append((int(row["trial"]),int(row[value])))
    for row in summary:
        pairing=grouped.pop(tuple(row[k] for k in keys))
        assert [i for i,_ in pairing]==list(range(1,int(row[count])+1))
        values=sorted(v for _,v in pairing)
        assert statistics.median(values)==float(row[median])
        assert values[math.ceil(.95*len(values))-1]==float(row[p95])
    assert not grouped


def highlight_best(values, format_spec=".3f", higher_is_better=False):
    """Emphasize each winner at the precision displayed in the report."""
    rendered = [format(value, format_spec) if value is not None else "—" for value in values]
    comparable = [Decimal(text.replace(",", "")) if text != "—" else None for text in rendered]
    choose = max if higher_is_better else min
    best = choose((value for value in comparable if value is not None), default=None)
    return [f"**{text}**" if best is not None and value == best else text
            for text, value in zip(rendered, comparable)]


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--historical",type=Path,required=True)
    parser.add_argument("--syntax",type=Path,required=True)
    parser.add_argument("--advanced",type=Path,required=True)
    parser.add_argument("--prepared",type=Path)
    args=parser.parse_args()
    historical=[]
    for name,expected,sizes in (("quick",240,{"small"}),("full",3840,{"base","large"})):
        saved=rows(args.historical/name/"trials.csv")
        assert len(saved)==expected and {r["size"] for r in saved}==sizes
        historical.extend(saved)
    syntax=rows(args.syntax/"summary.csv")
    syntax_raw=rows(args.syntax/"samples.csv")
    validate_timings(syntax,syntax_raw,["crypto","dataset","case","method"],
                     "elapsed_us","trials","median_us","p95_us")
    assert len(syntax)==144
    advanced=rows(args.advanced/"summary.csv")
    raw=rows(args.advanced/"samples.csv")
    validate_timings(advanced,raw,["dataset","case","method","access"],
                     "elapsed_ns","samples","median_ns","p95_ns")
    expected=rows(args.advanced/"oracle.csv")
    assert len(expected)==33 and len(advanced)==72
    hashes={(r["dataset"],r["case"]):r["result_sha256"] for r in expected}
    assert all(r["result_sha256"]==hashes[r["dataset"],r["case"]] for r in advanced)
    print("# LuaPersist 0.8 three-suite host results")
    print()
    print("Bold marks the best value for each measure. Ties at the displayed precision share the highlight.")
    print()
    print("| Suite | Completed evidence |")
    print("| --- | --- |")
    print(f"| Historical 1K, 10K, 100K CRUD and storage | {len(historical):,} operation summaries across quick and full |")
    if args.prepared:
        prep=rows(args.prepared/"summary.csv")
        assert len(prep)==5 and {r["samples"] for r in prep}=={"10"}
        print("| Historical 100K prepared update supplement | 50 verified updates across ten rounds |")
    print(f"| Lua syntax | {len(syntax_raw):,} timed observations across 16 workloads and three datasets |")
    print(f"| Advanced PQuery vs. prepared C/SQLite | {len(raw):,} timed observations across {len(advanced)} engine/case combinations |")
    print()
    print("The historical driver kept its original seed, CRUD, and sampling contract. "
          "Its quick and full raw results include each rotation. The prepared-update supplement uses closed seed copies and a different timing boundary.")
    print()
    print("## Historical CRUD and storage")
    print()
    print("Median of each engine rotation's reported p50, in microseconds. Batch latency is per complete batch. "
          "The archived historical scorecard retains all engines and cases.")
    print()
    print("| Rows | Operation | LP with LZ4 and Mbed TLS | C with SQLite |")
    print("| ---: | --- | ---: | ---: |")
    legacy=defaultdict(list)
    for row in historical:
        legacy[row["size"],row["operation"],row["engine"]].append(int(row["p50_ns"]))
    for size,n in (("small",1000),("base",10000),("large",100000)):
        for op,label in (("get","Single get"),("create1","Single insert"),("edit1","Single update"),
                         ("delete1","Single delete"),("many1000","Batch read 1,000"),
                         ("create1000","Batch insert 1,000"),("edit1000","Batch update 1,000"),
                         ("delete1000","Batch delete 1,000")):
            values = [statistics.median(legacy[size,op,engine])/1000 for engine in ("mbedtls","c")]
            print(f"| {n:,} | {label} | " + " | ".join(highlight_best(values, ",.3f")) + " |")
    print()
    print("## Selected syntax results")
    print()
    print("Median milliseconds on the same encrypted fixture and native module. The bundled syntax report has p95 and results for every case.")
    print()
    print("| Dataset and workload | PQuery 0.8 | LP 0.7 query API | Plain Lua through LP 0.7 |")
    print("| --- | ---: | ---: | ---: |")
    indices={(r["dataset"],r["case"],r["method"]):r for r in syntax}
    for dataset,case in [("mixed","three_first"),("skewed","reverse_absence"),("high-cardinality","three_count")]:
        ms=[float(indices[dataset,case,m]["median_us"])/1000 for m in ("pq","lp07","plain_lua")]
        print(f"| {dataset} · {case.replace('_',' ')} | "+" | ".join(highlight_best(ms))+" |")
    print()
    print("## Advanced queries")
    print()
    print("Every observation matched the TSV oracle. Entries report median / p95 in milliseconds. "
          "The separate bitmap arm is present only on full counts.")
    for dataset in ("mixed","skewed","high-cardinality"):
        print()
        print("### "+dataset)
        print()
        print("| Workload | Result rows or count | PQuery Phase 1 | C / prepared SQLite | PQuery bitmap |")
        print("| --- | ---: | ---: | ---: | ---: |")
        lookup={(r["case"],r["method"]):r for r in advanced if r["dataset"]==dataset}
        for case in (r["case"] for r in expected if r["dataset"]==dataset):
            base=lookup[case,"pquery"]
            results = [lookup.get((case, engine)) for engine in ("pquery", "sqlite-c", "pquery-bitmap")]
            median, p95 = [highlight_best([float(r[metric])/1e6 if r else None for r in results])
                           for metric in ("median_ns", "p95_ns")]
            formatted = [f"{mid} / {tail}" if r else "—"
                         for r, mid, tail in zip(results, median, p95)]
            print(f"| {case.replace('_',' ')} | {base['result_items']} | "+" | ".join(formatted)+" |")
    print()
    print("## Scope")
    print()
    print("C uses standard SQLite with prepared statements, 4 KiB pages, a 32-page cache, DELETE journaling, and FULL synchronous mode. "
          "PQuery uses LZ4 and Mbed TLS encryption with a 32-page tree cache. These are end-to-end host comparisons. "
          "SQLite and PQuery can visit different candidates and use different storage and paging mechanics to return the same IDs. "
          "The reopened case reopens database handles while leaving the OS file cache uncontrolled. "
          "Machine and memory scope details are in the environment records and raw results.")


if __name__=="__main__":
    main()
