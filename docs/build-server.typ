#import "style.typ": *
#show: template.with("Build-server benchmarks", version: "0.7")
= Run the extended comparison

Start from the development branch. The beta tag pins the SDK before this
launcher was added. An optional baseline builds that tag in isolation and
uses the same workload scripts on both versions. Run on a quiet POSIX host
with Git, a C compiler, Bash, Make, Python 3.9 or newer, Lua 5.4 or 5.5,
LuaRocks, Typst and pkg-config metadata for Lua, SQLite, OpenSSL and
libzstd. The first build fetches pinned LMDB, LZ4 and Mbed TLS sources.

```sh
git clone --branch development/0.7.0 https://github.com/WinLua/lua-persist.git
cd lua-persist
make doctor
make benchmark-update100k
```

== The missing 100,000-row update

The named target runs five rounds, each with fresh stores. It seeds
100,000 compact rows in untimed commits of 25. Each row has a group
index, a counter and a payload. The timed operation increments every
counter, leaves its index untouched and includes the commit. The Lua
callback runs once per selected row. The harness checks every ID, group,
payload and counter after timing. An automatic job must also complete
with no pending checkpoint. Prepared SQLite in C increments one counter
per ID in a single transaction. It uses FULL sync and a DELETE journal.

See `build/benchmarks/server-update100k/summary.csv`. For separate CPU,
allocation and chunk diagnostics use a fresh destination.

```sh
make benchmark-update100k SERVER_ARGS=--metrics \
  SERVER_OUT=build/benchmarks/diagnostics
```

== Reuse the 100,000-row fixture

For a faster update-only study, pass `--seed-fixtures` and choose a fresh
output directory.

```sh
make benchmark-update100k SERVER_ARGS=--seed-fixtures \
  SERVER_OUT=build/benchmarks/server-update100k-fixtures
```

The runner builds, verifies and closes one fixture per backend, then
copies it before each measured update. Bulk per-case CSVs record
`seed_ns`, `copy_ns`, `elapsed_ns` (the insert or update), and
`verification_ns`. The first case that builds a fixture records its
seed time and `fixture_verification_ns`. Bulk summary rows show the
total seed and fixture verification time and the median copy and case
verification time. Compare full wall time separately to include setup
and process overhead.
Each case still verifies all rows, and checks job completion where
applicable. Fixture mode opens an existing store, so analyze its operation
timings separately from the default seed-and-update series.

Fixtures and synthetic encryption keys stay in a private temporary
directory on the benchmark host. A resumed process rebuilds any fixtures
it needs and skips completed rounds.

=== Prepare a dataset separately

Use a dedicated private directory outside the checkout to prepare seeds
once and reuse them across independent runs. Run `make host` first.

```sh
fixture_dir=/tmp/luapersist-fixtures-100k
mkdir -m 700 "$fixture_dir"
bash -ec 'source platform/host/env.sh; python3 -B benchmarks/transactions.py \
  --sizes 100000 --providers mbedtls,openssl,c --operations update \
  --seed-fixtures "$1" --prepare-fixtures --output build/benchmarks/seed-100k' \
  prepare "$fixture_dir"
make benchmark-update100k SERVER_ARGS="--fixture-dir '$fixture_dir'" \
  SERVER_OUT=build/benchmarks/update-from-prepared-100k
```

Run the last command again with a new output directory to test another
set of update options on pristine copies. Preparation identifies seeds
by SDK and driver fingerprint, backend, size and storage settings. Use
the lower-level transactions launcher with a different `--sizes` value
to prepare and test a different row count. With `--require-fixtures`,
the launcher stops if the matching dataset is missing. Remove the private
directory when it is no longer needed. It contains synthetic test keys.

== Smoke test and large workloads

```sh
make benchmark-server
make benchmark-server SERVER_OUT=build/benchmarks/extended \
  SERVER_ARGS="--suite extended --baseline v0.7.0-beta.1"
make benchmark-server SERVER_OUT=build/benchmarks/pc \
  SERVER_ARGS="--suite extended --profile pc --sizes 10000,100000"
```

Use trusted local tags or commits for baselines. The baseline build runs
their host build scripts. Select a separate output directory per study.
Keep tags available on shallow CI clones. The extended preset runs one
round at each of 10K, 100K, 1M and 10M. Choose `--rounds 5` for repeated
comparisons. Run families sequentially. Allow long runtimes for the
10M cases, especially with fixed commits of 25. Pass `--plan` to print
the schedule. Select `--families bulk,indexed,traffic` to run a subset.

#pagebreak()
= Profiles and result interpretation

The RAM32 profile measures encrypted LZ4 and AES-256-GCM native files
with Mbed TLS and OpenSSL, a 32-page cache, 32 dirty pages and a fixed
384 KiB native pool. The PC profile uses the unpooled OpenSSL module,
256 cache pages and 64 dirty pages. Lua memory is separate. Each
profile includes a plain SQLite+C control for bulk and indexed operations.

- *bulk* covers atomic insert and update, fixed chunks and automatic
  native jobs. RAM32 suites also exercise plain native, SDK SQLite and
  LMDB controls outside the named 100K test. Use `--chunk` to set the
  fixed transaction size. SQLite+C has no resumable job contract.
- *indexed* covers scalar, compound and absent secondary indexes. It
  measures insert, value change, key change, ID match, rejection, miss,
  a 20-ID inclusive range and 30 independent edits. It reopens and checks
  the stored values and revisions. *traffic* runs separately, including
  delete and SQLite file and rollback journal accounting.
- *rebuild* compares direct and sorted offline loading with encrypted
  stores. Through 1M rows it also restarts after two committed steps.
  Rebuild downtime sums the measured phases across that restart. Process
  wall time includes restart overhead. *recovery* separately exits the
  writer process partway through an automatic update, resumes from a
  new process and verifies each increment exactly once through 1M rows.
- *footprint* records Lua source and stripped module sizes and host
  binary sections. Use the platform qualification tests for firmware
  placement and physical hardware for endurance and power-loss tests.

== Evidence and resumption

The runner checks available space before each task using 4,096 bytes per
row plus a 1 GiB reserve. This estimate is conservative and cannot prevent
other processes consuming free space. Provider limits remain in force.
A completed matrix with capacity limits exits 75 and lists affected tasks
in `complete.json`. Check the per-task results before comparing engines.

Repeat the same command with `--resume` added to `SERVER_ARGS`. The runner
checks the machine, configuration, build and driver hashes and completed
results before skipping tasks. A partial bulk task keeps its verified
cases. Only the interrupted bulk case starts with a fresh store. Other
partial tasks restart from the beginning. Checkpoint recovery of an SDK
job is a separate test. Keep the
output on persistent storage and avoid archiving unfinished workspaces.

Times in the summary are nanoseconds. For sampled operations the summary
uses medians of per-run medians. Across-round p95 and p99 require at
least 20 and 100 rounds. Raw CSVs retain within-run samples and memory
counters. A positive delta means more time than the baseline. Missing
metrics are blank. Instrumentation affects timing. Growth counts include
positive Lua reallocations. Forced GC runs outside the timer. Process
peaks include setup and validation. Bytes issued to storage cannot
establish physical flash wear.
