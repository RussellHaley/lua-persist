# Three LuaPersist benchmark suites

Use a separate SDK checkout for a benchmark run. Build on the host where you will run, then execute one timed suite at a time. Keep the host-specific results separate.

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

This reruns all 16 cases on all three datasets, using the archived Phase 1 SDK, tagged 0.7 query API, and plain Lua through 0.7. The default is 11 trials per arm with Mbed TLS. Use `PQUERY_SYNTAX_ARGS='--trials 31 --crypto mbedtls openssl'` for the longer two-provider comparison. The fixture manifest is checked before timing.

To check the manual directly:

```sh
python3 -B benchmarks/pquery-suites/manual.py --bundle /path/to/pquery-fixtures \
  --manual /path/to/pquery-0.8-review.md --out build/benchmarks/manual-examples.json
```

The test manifest records implemented examples separately from proposals. Review its expected results when changing the manual.

## 3. Advanced PQuery and C with SQLite

```sh
make benchmark-pquery-fixtures PQUERY_BUNDLE=/path/to/pquery-fixtures \
  PQUERY_SQLITE_FIXTURES=/path/to/sqlite-fixtures
make benchmark-pquery-sqlite PQUERY_BUNDLE=/path/to/pquery-fixtures \
  PQUERY_SQLITE_FIXTURES=/path/to/sqlite-fixtures \
  PQUERY_SQLITE_OUT=build/benchmarks/pquery-sqlite-rerun PQUERY_SQLITE_ARGS='--bitmap .'
```

Prepare SQLite once. Archive the closed SQLite databases with their manifest and schema. The runner verifies both engine snapshots against those hashes and copies the databases before each arm. SQLite preparation also checks all three tables against the TSV exports. Do not regenerate the exact SQLite snapshot when testing a byte-for-byte replay.

The main comparison is archived PQuery Phase 1 with LZ4 and Mbed TLS vs. unencrypted, uncompressed C with SQLite prepared SQL. `--bitmap .` adds the active checkout as a separate count arm. The default is 21 timed warm samples per case, except the explicit reopened case, which reopens the connection before each measured request. The OS file cache is uncontrolled.

The query contract is an exact ordered ID list or a scalar count. C materializes a new result for each request. SQLite uses the configured indexes and keyset SQL to produce the same observable first screen or full traversal as PQuery. SQLite can traverse a different number of internal candidates. PQuery uses bounded pages and records empty continuation pages separately. SQLite batches keyset reads within a read transaction, while PQuery opens a reader per page. The fixtures receive no concurrent writes during paging. Both sides check results outside the timer. The rollback and commit test mutates only disposable copies and times the count after reopening.

The output includes per-sample nanoseconds, median and p95, oracle result hashes, and query-plan and counter records. Lua and SQLite allocator peaks and process RSS cover the arm process, including warmup. PQuery's native owner peak includes provider memory and has its own reporting column. Counter records refer to different engine scopes and should be compared by their definitions. Host peaks and reopening results depend on the host environment.

## Portability

Copy the original PQuery fixture archive and the SQLite fixture archive together. Use the historical host-build and prepared-transaction scripts on the destination machine. The same logical schedule is portable even when a historical native fixture's build fingerprint requires regeneration. Synthetic test keys and generated databases belong with fixture artifacts outside Git.
