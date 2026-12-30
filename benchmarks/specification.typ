#import "../docs/style.typ": *
#show: template.with("Matched benchmark contract",version:"v3")
= Reproducing the comparison
#note[Run `make doctor` then `make verify` and `make benchmark-full` in a clean checkout. Use an idle, powered host. Preserve the Git revision and the environment record. A complete v3 run has 128 fresh processes and 3,840 operation summaries.]

== Data and scheduling
The quick check uses 100 contacts, 1,000 messages and 100 jobs. Full base uses 1,000, 10,000 and 1,000. Large uses 10,000, 100,000 and 100,000. Each round rotates the starting engine by one position. Every engine takes every position once at each full size. All trials have independent files. Disposable key material is outside the repository evidence. Quick and scale use one round.

The common 64 message bodies are 96 bytes each. Every fourth body uses a deterministic hexadecimal prefix. The others repeat padded text. This favors compression. Seed contacts, messages and jobs in separate transactions of 25. Process each job batch. Close, reopen and confirm the queue state. Timings include correctness checks for reads. Setup and reopens are outside the operation timings.

== Reads
+ Dispersed single. Read 500 IDs using `1 + (i * 7919) % N`. Use 300 indexed phone lookups. Repeat latest 20 ordered by descending timestamp 100 times, then project just the peer IDs. All timestamps are unique.
+ Random single. Start at 73421. Advance the 32-bit state by multiplying by 1664525 and adding 1013904223, retaining the low 32 bits. Use one plus the high 32 bits of state times N. Time 4,000 accesses individually.
+ Random 100. Reset the generator to 8913 per mode. Time 40 groups of 100 draws with replacement. Compare separate lookups to one read transaction per group. LuaPersist uses `getMany`. Direct SQLite loops over prepared gets within BEGIN and COMMIT. Validate IDs, body, peer, flag and order.
+ Sequential. Read IDs 1 through 1,000 ten times. Compare independent requests with four groups of 250 within each timed sample. These windows run against an increasingly warm store. Reopen does not flush the OS page cache.
#pagebreak()
= Mutations and reporting
The original dispersed edit changes 100 flags. Enqueue 50 individual jobs, reopen, dispatch them and reopen again. Verify receipts and record counts. The additional CRUD sequence uses fresh IDs above the original maximum, so earlier edits cannot satisfy the update checks.

#table(columns:(1.3fr,1fr,1fr,2fr),
[*Label*],[*Repeats*],[*Commit size*],[*IDs per timed group*],
[Single],[100],[1],[One new ID],
[20],[10],[20],[20 consecutive IDs],
[100],[3],[25],[100 permuted IDs],
[100 serial],[3],[1],[Same permutation],
[1,000],[1],[25],[1,000 consecutive IDs])
The permutation is `(37 * j + 17) % 100` for zero-based j. These are new cohorts. Only the read window selects the latest records from the original inbox. After each create, edit and delete phase reopen and verify every affected ID and total count. The SQL paths use prepared statements, 4 KiB pages, FULL synchronization, DELETE journals, a 64 KiB cache target and a 256 KiB heap limit. The host uses the installed SQLite default VFS. LMDB uses a private 256 MiB map. Both encrypted rows use LZ4 with AES-256-GCM and the simulated 384 KiB internal pool. Mbed TLS is the default encrypted provider and comparison baseline. OpenSSL is shown alongside it. Both host providers use OpenSSL for random nonce generation. Plain and LZ4 native paths retain general defaults.

The environment record captures exact source hashes, pinned LMDB, LZ4 and Mbed TLS revisions, installed library versions and hashes of the built host modules. The module hashes identify the binaries used for that run and are not required on a machine validating published results. Host measurements do not qualify handset hardware or U5 acceleration.

== Statistics and limits
Each TIME row contains group count, total nanoseconds, nearest-rank p50, p95 and p99 and worst. Report medians across trials and the absolute worst sample. Throughput divides sample count by median elapsed seconds. Sparse phases have insufficient tail samples. Resource columns repeat process peaks taken before final base verification, with logical file length after close. Native writes are cumulative engine counters. Other paths have no equivalent write meter here. Zero in non-applicable component columns means unavailable. The tests do not separate GC pauses, physical writes or write amplification.

Only publish a validated clean full run with `make update-readme`. Compare against the previous published run first with `make benchmark-compare`. A new method needs a new version and baseline. The explicit `publish-new-series` command accepts only the v2 to v3 transition after the prior results have been archived at `benchmarks/results/matched-v2`. Ordinary publication rejects changes to the contract or comparison environment. The v2 archive remains independently validatable. Never combine the ten-phase historical study, the eleven-phase matched32 archive and the thirty-phase contracts into a single time series.
#pagebreak()
= Separate SDK lifecycle measurements
The `make benchmark-sdk` command uses seven fresh encrypted LPS3 processes per provider with the bounded pool and alternates provider order. It writes `build/benchmarks/sdk/lifecycle.csv`. Each trial processes 1,000 initial rows and measures operations separately from the provider comparison.

#table(columns:(1fr,2.4fr),
[*Phase*],[*Meaning*],
[Growth and reopen],[Insert 40 groups of 25 records, then measure 20 checked closes with reopen and collection registration.],
[Cold and warm],[Read the same key after each explicit native cache purge, then repeat without purging. Purge time is excluded. The OS may still cache pages.],
[Counts and range],[Verify the full count, a filtered count and the newest 20 in descending order.],
[Rollback],[Abort a transaction after deleting one row and verify that the original remains.],
[Autocommit and draft],[Compare implicit transactions on direct updates with editing a draft, checking dirtiness and explicitly saving. A detached result does not save itself on assignment.],
[Observer],[Commit a change to a visible row and dispatch exactly one delivery.],
[Delete and compact],[Delete 900 rows in groups of 10. Time a bounded loop to compaction completion. Reopen and verify survivor data and deletion.],
[Allow and deny],[Use a policy owner. Measure complete authorized and rejected request calls separately. Assert denial before returning values.])

Heap columns show live Lua bytes before, after and following one forced full collection per phase. Forced collection time is recorded outside timed operations and differs from automatic pauses. Native peak and cumulative issued bytes are per owner and reset at reopen. The policy owner does not expose internal counters. Negative sentinels mark unavailable counters. RSS and process Lua peak repeat across a trial. Lifecycle observations use no SQL equivalent and remain outside the main comparison.

The million-row check separately runs the encrypted thirty-phase workload once per provider. It uses 1,000 contacts and 1,000 jobs. The compact plaintext configurations have lower size ceilings. See `build/benchmarks/scale/million-mbedtls.log` and `million-openssl.log` for timing and resource fields. Treat each trial as a capacity check.


== Separate numeric field measurements

Run `make benchmark-types` for the paired integer and float workload. The integer and float cases exercise the same SDK operations and retain the same integer IDs and sort keys. The changed payload field uses either a signed 32-bit integer or a Lua float. This suite measures the cost of that choice in managed records. The matched contract continues to measure the existing inbox workload. See `docs/benchmark-refresh.typ` for the type workload, results and evidence paths.

== Random batch read profiling

Run `make benchmark-read-profile` to profile the encrypted 32-page inbox and the resident compact decoder. This diagnostic builds a separate inbox-only fixture and retains the matched random-100 ID schedule. Both crypto providers read the same seeded file. Compare key construction, raw lookups, resident decoding and the public SDK call as separate measurements. See `docs/read-profile.typ` for methods, paired results and fixture caveats.

== Compound index diagnostics

Use `make benchmark-indexed` with `INDEX_ARGS`. Each invocation writes
an environment record and fresh trials. Compare arms within the same
invocation and retain the group distribution and both memory limits.
The default compound test rotates across 64 groups. Select 2 to 4,096
with `--groups`. Use `--distribution cyclic` for round-robin order,
`grouped` for contiguous groups, `random` for a deterministic hash
or `skewed` for approximately four in five rows in group zero.
`--extra-index` adds a scalar timestamp index to the compound case.

```sh
make benchmark-indexed INDEX_ARGS="--cases compound --engines mbedtls,openssl --distribution random --traffic"
make benchmark-indexed INDEX_ARGS="--cases compound --engines openssl --profile pc --cache-pages 256 --dirty-pages 128"
```

Repeat PC runs at 32, 64 and 128 dirty pages to isolate that variable.
The SQLite control retains its 64 KiB cache, rollback journal, full syncs
and plain prepared statements. Repeat latency runs without `--traffic`.
The newest-20 fixture checks up to 20 rows per group, including sparse
and empty groups. Its expected-row tables are outside the read timer but
can affect process memory measurements. Report native allocation separately.

== Release 0.7.0 baseline

The previous v3 run is archived in `benchmarks/results/matched-v3-ae23c1c`.
The SDK, build and workload sources changed. In particular the catalog
fixture retains first-write timing via a compatibility declaration and the
runner gained a conditional NOR hook. The 0.7.0 run starts a separate
series with the same v3 schedule. Do not compute version deltas across
the series. The publication transition verifies the original revision,
archived evidence, dependencies, fixture and host. Routine publication and
comparison still require matching source hashes.

== Open observation for 0.8.0: delete20
The local M4 Max comparison before and after the grouping and set-difference changes found a possible small-batch slowdown at 100,000 messages. This v3 phase times twenty individual deletes in one transaction over ten consecutive cohorts. It never calls `deleteMany`. The twelve matched process pairs combine eight alternating rounds and four rounds with reversed order. The changes shown are medians of within-pair percentages, which can differ from the ratio of the displayed medians.

#table(columns: 6,
  [Provider], [Before µs], [After µs], [p50 change], [p95 change], [Slower],
  [Mbed TLS], [*386.13*], [401.00], [+3.6%], [+3.7%], [7/12],
  [OpenSSL], [*289.17*], [295.85], [+7.4%], [+5.4%], [8/12])
Keep this observation open. Order affected the magnitude. The workload does not load the grouped-query implementation and no causal change has been established. Repeat with more independent cohorts and record per-transaction bytes and syncs before attributing the difference to the storage engine. Suite 4 compares multiple ways to delete twenty inventory rows on new data. It cannot resolve the historical before/after comparison on its own.

== Suite 4 workload diversity
Run this separate experiment with #raw("make benchmark-diversity-fixtures"), #raw("make benchmark-diversity"), #raw("make benchmark-diversity-memory") and #raw("make benchmark-diversity-report"). The existing v3 contract above remains unchanged.

Use 1,000, 10,000 and 100,000 main records in each of five models. Size labels count the principal table, not the sum across tables. Preserve the independent Python answer vectors, exported TSVs, SQLite stores and LPS3 snapshots. Check every answer in order and verify postconditions on a reopened database for each write.

The workload includes joined retail facts, playlist sets with five overlap fractions, device telemetry, a sparse calendar and transactional stock management. A read sample covers query construction and execution in LP or prepared statement execution and result extraction in C. The two-page tests include both reads. The first request runs separately from 21 warm repetitions. Writes use 21 new private copies per engine and include commit or rollback. The Lua collector runs normally during each request. Explicit collection is outside timing. SQLite uses a 32-page cache and FULL synchronization. Neither arm resets the OS file cache.

The memory test uses a fresh stripped runtime per case and an independent 512 KiB host Lua cap. Record cap failures even when diagnostic retries succeed. Keep the unclamped NuttX simulator separate. Its startup and request peaks cover the Lua allocator and exclude native owner memory, task stack and UI. A simulator result alone does not qualify the physical handset.
