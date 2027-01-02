# Four LuaPersist benchmark suites

Use a separate SDK checkout for a benchmark run. Build on the host where you will run, then execute one timed suite at a time. Keep the host-specific results separate.

The timing suites have a separate correctness companion. Run `make conformance` to create `build/conformance/index.html`, `api.csv` and `runs.json`. Public declarations on registered Lua objects are discovered in a temporary source copy. The checked-in `spec/sdk/api-080.txt` also detects deletions. Add new public objects, aliases and closures to `scripts/conformance.py` when extending the API. Entry coverage includes indirect calls and expected errors. It does not measure native branches. `make verify` runs the original code and packaging checks.

Use `make benchmark-pquery-manual PQUERY_BUNDLE=/path/to/pquery-fixtures` for the 42 runnable examples in `manual.md`. The historical fixture archive supplies the 0.7 sources and native binaries for its original host. Supply compatible builds when moving to a new host.

## 1. Historical CRUD and storage

```sh
make benchmark-pquery-crud PQUERY_CRUD_OUT=build/benchmarks/pquery-crud-rerun
```

This runs the existing quick and full drivers unchanged. Quick uses the 1K fixture, and full uses the 10K and 100K fixtures and all eight engine rotations. Their canonical inputs include the seeded body corpus and the original driver schedules. Each historical engine process seeds its own database as part of that historical contract. The wrapper verifies the raw timing CSVs against their environment records and copies both together with the body fixtures to the supplied fresh result directory.

For the historical 100K prepared update study, keep the existing entry points. Use a fixture directory with mode 0700 and a separate output path for preparation and timing.

```sh
make host
mkdir -m 700 build/prepared-update-fixtures
bash -ec 'source platform/host/env.sh; python3 -B benchmarks/transactions.py \
  --sizes 1000,10000,100000 --providers mbedtls,openssl,c --operations update \
  --seed-fixtures build/prepared-update-fixtures --prepare-fixtures \
  --output build/benchmarks/pquery-update-prepare'
make benchmark-update100k SERVER_ARGS='--rounds 10 --fixture-dir build/prepared-update-fixtures' \
  SERVER_OUT=build/benchmarks/pquery-update100k
```

The existing `benchmark-server` target also retains the original extended 10K and 100K cases. Its prepared-update fixture fingerprint includes build provenance. A host with a different fingerprint can regenerate compatible fixtures from the same schedule. Keep preparation, copying, timing and verification separate.

## 2. Lua syntax

Extract the earlier PQuery performance bundle into a local directory. Keep its `datasets`, `sdk`, `native`, and `results/full/input-sha256.txt` together. The packaged native libraries are for the original Mac and Lua ABI. Rebuild matching native modules for other hosts and place them under the bundle's `native/mbedtls` and `native/openssl` paths.

```sh
make benchmark-pquery-syntax PQUERY_BUNDLE=/path/to/pquery-fixtures \
  PQUERY_SYNTAX_OUT=build/benchmarks/pquery-syntax-rerun
```

This reruns all 16 cases on all three datasets, using this checkout, tagged 0.7 query API, and plain Lua through 0.7. The default is 11 trials per arm with Mbed TLS. Use `PQUERY_SYNTAX_ARGS='--trials 31 --crypto mbedtls openssl'` for the longer two-provider comparison. The fixture manifest is checked before timing.

Use `PQUERY_SYNTAX_ARGS='--archive'` for the original bundled SDK and bindings. Use `--candidate /path/to/sdk` to select another source directory. Only PQuery uses the selected build. Both 0.7 methods keep their original release modules. The saved `selection.json` records both source trees and the native and driver hashes. The wrapper checks the input hashes before and after timing. Choose a fresh output directory for each run.

After `make host`, check the manual with the command below.

```sh
python3 -B benchmarks/pquery-suites/manual.py --bundle /path/to/pquery-fixtures \
  --manual benchmarks/pquery-suites/manual.md --out build/benchmarks/manual-examples.json
```

Every Lua block must run with assertions on its stated SDK. Review its expected results when changing the manual.

## 3. Advanced PQuery and C with SQLite

```sh
make benchmark-pquery-fixtures PQUERY_BUNDLE=/path/to/pquery-fixtures \
  PQUERY_SQLITE_FIXTURES=/path/to/sqlite-fixtures
make benchmark-pquery-sqlite PQUERY_BUNDLE=/path/to/pquery-fixtures \
  PQUERY_SQLITE_FIXTURES=/path/to/sqlite-fixtures \
  PQUERY_SQLITE_OUT=build/benchmarks/pquery-sqlite-rerun PQUERY_SQLITE_ARGS='--bitmap .'
```

Prepare SQLite once. Archive the closed SQLite databases with their manifest and schema. The runner verifies both engine snapshots against those hashes and copies the databases before each arm. SQLite preparation also checks all three tables against the TSV exports. Do not regenerate the exact SQLite snapshot when testing a byte-for-byte replay.

For the 0.8.0 additions, pass `PQUERY_SQLITE_ARGS='--extended'` to the SQLite target. This preserves the original cases and adds a three-way projected inbox, left-joined history, cross product, grouped unread counts and a sender set difference. The first 20 tuples are compared as a flat sequence in row order against a TSV oracle. Missing contacts use zero in the left-join comparison because these synthetic IDs start at one. Grouping counts all messages in each emitted group. The set difference includes unknown IDs. It is different from reverse absence over known contacts. Use `--only` followed by case names for focused checks.

The grouped-count and sender-difference cases record the executed index, whether the terminal read keys alone, and the seek count when available in the `terminal` array of `counters.jsonl`. The `work` array includes primary fetches and decoded bytes at positions three and four. An unavailable measurement on an older SDK is distinct from a measured zero. To compare the same two source trees and prepared SQLite, use `PQUERY_SQLITE_ARGS='--extended --control /path/to/before --candidate . --trials 21'`. The two Lua arms normally share the native library. Add `--control-native /path/to/before/build/host/pool-mbedtls` to test a binding change. The environment file records both hashes.

The main comparison is the current checkout of PQuery with LZ4 and Mbed TLS vs. unencrypted, uncompressed C with SQLite prepared SQL. `--bitmap .` adds the active checkout as a separate count arm. The default is 21 timed warm samples per case, except the explicit reopened case, which reopens the connection before each measured request. The OS file cache is uncontrolled.

The query contract is an exact ordered ID list or a scalar count. C materializes a new result for each request. SQLite uses the configured indexes and keyset SQL to produce the same observable first screen or full traversal as PQuery. SQLite can traverse a different number of internal candidates. PQuery uses bounded pages and records empty continuation pages separately. SQLite batches keyset reads within a read transaction, while PQuery opens a reader per page. The fixtures receive no concurrent writes during paging. Both sides check results outside the timer. The rollback and commit test mutates only disposable copies and times the count after reopening.

The output includes per-sample nanoseconds, median and p95, oracle result hashes, and query-plan and counter records. Lua and SQLite allocator peaks and process RSS cover the arm process, including warmup. PQuery's native owner peak includes provider memory and has its own reporting column. Counter records refer to different engine scopes and should be compared by their definitions. Host peaks and reopening results depend on the host environment.

## Portability

Copy the original PQuery fixture archive and the SQLite fixture archive together. Use the historical host-build and prepared-transaction scripts on the destination machine. The same logical schedule is portable even when a historical native fixture's build fingerprint requires regeneration. Synthetic test keys and generated databases belong with fixture artifacts outside Git.

### Comparing two planner builds

Use complete SDK roots with a `persist/` directory. Keep both fixed during the run. The same native module and encryption settings serve both arms. The original archived comparison is still the default.

```sh
make host
source platform/host/env.sh
cc -O2 -Ibenchmarks/workloads benchmarks/pquery-suites/meter.c \
    $(pkg-config --cflags --libs lua) -o build/host/pquery-meter
python3 -B benchmarks/pquery-suites/advanced.py \
    --bundle /path/to/pquery-fixtures --sqlite /path/to/sqlite-fixtures \
    --control /path/to/control --candidate . --lua-runner build/host/pquery-meter \
    --out build/benchmarks/paired-plans --trials 21
```

Add `--only three_collection_count reverse_absence` for a targeted replay. For an independent allocator stress check, set `PQ_LUA_LIMIT=524288` only with this meter and use a fresh output directory. The limit covers the entire Lua VM, including loaded source and timer output buffers. It excludes native storage and process overhead. The VM may collect more frequently under pressure. Keep capped results separate.

The `lua` array in counters.jsonl gives live bytes after collection and subsequent peak growth for one extra instrumented query. The `work` array records native read delta, written byte delta, primary fetches, decoded bytes, membership entries, sampled rows, primary scan switch and index checks. The `stats` array gives outer visits, probes, cache hits, pages, empty continuations and bitmap word bytes. The measured requests run without stats. Each timing and the separate instrumented result must match the oracle.

### PTree time-window experiments

The optional `windows.py` runner compares the previous and tuned planners, a covering timestamp and an extra compact unread/timestamp index. Use separate frozen SDK roots, each containing `persist/`. Build the meter as above. For the primary Mac series the native directory was `build/host/pool-mbedtls-software`. Select the equivalent compiled pool on your platform.

```sh
python3 -B benchmarks/pquery-suites/windows.py --bundle /path/to/pquery-fixtures \
    --control /path/to/previous --candidate . --meter build/host/pquery-meter \
    --native build/host/pool-mbedtls --prepare --stores /path/to/new-stores \
    --out build/benchmarks/windows --trials 21
```

Preparation copies the baseline and rebuilds alternate schemas from the saved TSVs. Source inputs are verified first. Store hashes are checked before and after the experiment. Reuse the resulting directory without `--prepare` and supply a fresh output directory. Use `--mode reads` or `--mode writes` to isolate either side. For a separate host memory pilot, `--pace` collects between pages and before output. All arms keep encryption, compression and 32 cache pages. Use the synthetic fixture key only for these disposable databases.

### Indexed lookups and insert regression checks

Use the extracted lookup study as `LP_LOOKUP_BUNDLE`. It supplies the frozen `sdk/release`, `sdk/before` and `sdk/candidate` trees, the 64 saved bodies and `reference.json`. A version name refers to a subdirectory containing `persist/`. To measure a newer SDK, copy its `persist/` into a new version directory in a working copy of the bundle and pass that name in `--versions`. Keep the release snapshot for seeding. Build the host modules first and run each command separately.

```sh
export LP_LOOKUP_BUNDLE=/path/to/extracted/lookup-study
python3 -B benchmarks/pquery-suites/lookup/bench.py --host build/host \
    --versions release before candidate --rounds 9 --tests phone insert \
    --out build/benchmarks/lookup-focused
python3 -B benchmarks/pquery-suites/lookup/bench.py --host build/host \
    --versions release before candidate --rounds 6 --tests historical \
    --sizes small base large --out build/benchmarks/lookup-historical
python3 -B benchmarks/pquery-suites/lookup/many.py --host build/host \
    --out build/benchmarks/lookup-insert-many
```

The historical run keeps the v3 workload intact. The focused test uses fresh copies of a sealed 10K seed within each provider and round. It measures construction, execution of prepared query objects and the complete operation. The 300 prebuilt objects are diagnostic fixtures. The paused collector phase estimates temporary allocation and stays outside normal timings. The insert test expands the original three groups to 32. The separate insertMany run uses the fill API within the same 25-row commits. Use fresh output names and complete rotations.

For two SDKs that both support deferred previews, use `windows.py --mode reads --matched` to compare all three existing layouts. Omit `--matched` to replay the earlier comparison against the pre-deferral SDK.

## Suite 4 · Workload diversity

Run from the SDK root with Python 3.11 or newer and the host prerequisites. Use a new results path for each campaign. The existing three-suite command still runs its original workload.

    make benchmark-diversity-fixtures
    make benchmark-diversity
    make benchmark-diversity-memory
    make benchmark-diversity-report

Copy the entire fixture directory to reuse the same encrypted and SQLite snapshots. Use `DIVERSITY_FIXTURES=/path/to/fixtures` and `DIVERSITY_OUT=build/benchmarks/replay-1` on the above commands. If using sealed fixtures, skip the creation step. The runner verifies their SHA-256 manifests before and after the campaign. To select a subset use `DIVERSITY_ARGS='--datasets music inventory --sizes 1000 10000'`. For an exploratory timing pass use `DIVERSITY_TRIALS=3`. Keep full results separate. The report validates the case, engine, sample and result inventories.

The targets use LZ4, AES-256-GCM, 32 cache pages and both the Mbed TLS and OpenSSL bindings. The third arm is plain SQLite in C with prepared statements, FULL synchronization, DELETE journal and 32 pages. Each generator defines the schema, deterministic source records, independent Python expected results and matching SQL. Matching logical indexes have different physical layouts. Only the public synthetic fixture key belongs with these snapshots.

Retail covers purchases, a four-collection join, payment absence and fan-out. Music compares 0%, 10%, 50%, 90% and 100% playlist overlaps plus streamed and materialized groups. Telemetry covers tied timestamps, negative extremes, bounded reads and device filtering. Organizer uses sparse IDs, overlapping events and occasional 4 KiB logical notes across four chunks. Inventory exercises both bulk-write styles, transaction rollback, commits and twenty-row deletes. The latter use different data from the historical v3 regression.

Each read process records one first request, 21 warm requests by default and an untimed LP diagnostic pass. The OS cache is uncontrolled. LP builds queries per request. C prepares SQL outside timing and reuses it. Both pagination tests consume two pages using a cursor. Each write reopens a fresh copy after mutation and checks the postcondition outside the timer. Each result must exactly match the stored vector. The first official sample and p99 in short runs have limited statistical resolution.

The memory target compiles the SDK runtime and cases with stripped Lua bytecode and replays every case in a fresh process with a 512 KiB Lua allocator ceiling. A cap failure remains recorded even when a separate 32 MiB diagnostic replay succeeds. To include the RAM32 simulator, use an equipped handset checkout and a Python interpreter with pexpect. Run the following before generating the report.

    python3 -B benchmarks/pquery-suites/diversity/pressure.py --fixtures build/diversity-fixtures --out build/benchmarks/diversity/nuttx --sim /path/to/meter32 --handset /path/to/feature-phone/software

The simulator must have the matching LuaPersist binding, /data host directory mapping and measure() Lua allocator meter. The host and simulator run independently. Lua heap excludes native pages, task stack, UI and other firmware memory. The simulator is uncapped. A low simulated peak alone cannot qualify a phone release.

For the optional SQLite statistics check, run this after timing. It analyzes disposable copies of the 100K SQLite snapshots and validates every read against the same expected vector. Rerun the report target to see the additional plans and timings. Use an identical pkg-config environment for both passes.

    bash -ec 'source platform/host/env.sh; python3 -B benchmarks/pquery-suites/diversity/analyze.py --fixtures build/diversity-fixtures --out build/benchmarks/diversity/analyzed --sizes 100000 --trials 21'

At 100K, `device_index` explicitly orders by ID. Its name describes the indexed field in the predicate. Check the plan to see whether it actually uses the index. The `device_seek` companion drops the explicit order and requires an index. Their vectors are equal on these fixtures. An application that needs guaranteed ordering must preserve that requirement.

## Check the 512 KiB Lua heap limit

Run this after preparing the original PQuery bundle and the Suite 4 inventory fixtures.

```sh
make check-pquery-memory PQUERY_BUNDLE=/path/to/pquery-fixtures DIVERSITY_FIXTURES=/path/to/diversity-fixtures
```

The check runs both encrypted, compressed providers on disposable copies. It compares the first and warm results against the source TSV count and order-sensitive checksum, including the two full ID arrays and a streaming visitor. It also rolls back a related update on 10K inventory rows and checks the reopened store. Allocation failure fails this target immediately. Native storage, stacks and the rest of the application need separate memory budgets. For the wider workload inventory, run `benchmark-diversity-memory`.
