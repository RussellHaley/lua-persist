#import "../docs/style.typ": *
#show: template.with("Matched benchmark contract",version:"v2")
= Reproducing the comparison
#note[Run `make doctor` then `make verify` and `make benchmark-full` in a clean checkout. Use an idle, powered host. Preserve the Git revision and the environment record. A complete run has 98 fresh processes and 2,940 operation summaries.]

== Data and scheduling
The quick check uses 100 contacts, 1,000 messages and 100 jobs. Full base uses 1,000, 10,000 and 1,000. Large uses 10,000, 100,000 and 100,000. Each round rotates the starting engine by one position. Every engine takes every position once at each full size. All trials have independent files. Disposable key material is outside the repository evidence.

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
The permutation is `(37 * j + 17) % 100` for zero-based j. These are new cohorts. Only the read window selects the latest records from the original inbox. After each create, edit and delete phase reopen and verify every affected ID and total count. The SQL paths use prepared statements, 4 KiB pages, FULL synchronization, DELETE journals, a 64 KiB cache target and a 256 KiB heap limit. The host uses the installed SQLite default VFS. LMDB uses a private 256 MiB map. Only the encrypted row uses LZ4 with AES-256-GCM and the simulated 384 KiB internal pool. Plain and LZ4 native paths retain general defaults.

== Statistics and limits
Each TIME row contains group count, total nanoseconds, nearest-rank p50, p95 and p99 and worst. Report medians across trials and the absolute worst sample. Throughput divides sample count by median elapsed seconds. Sparse phases have insufficient tail samples. Resource columns repeat process peaks taken before final base verification, with logical file length after close. Native writes are cumulative engine counters. Other paths have no equivalent write meter here. Zero in non-applicable component columns means unavailable. The tests do not separate GC pauses, physical writes or write amplification.

Only publish a validated clean full run with `make update-readme`. Compare against the previous published run first with `make benchmark-compare`. A new method needs a new version and baseline. Never combine the ten-phase historical study, the eleven-phase matched32 archive and these thirty phases into a single time series.
