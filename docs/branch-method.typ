= How the tests ran
== Common workload
The encrypted LPS3 fixture contained 100,000 binary records, repetitive message bodies and a timestamp index. All variants used LZ4 and AES-256-GCM with an opaque test key. Each of 24 blocks rotated six fresh processes across copies of one seed file. The report highlights three arms. The full CSV includes the previous SDK before extended clearing, a heap cap and an isolated allocator change as historical controls.

The main total sums four sets of 4,000 primary gets, 100 individually committed edits and their five explicit purges. The primary sets visit recent records, repeat that pattern, stride the full key space and return to recent records. Separate uniform random, sequential and indexed phases each end in a purge. They are excluded from the main total. Every run reopens and checks its edits. Time columns show medians of per-process results. P50 refers to a typical individual operation. Whole-phase totals include slower misses.

== Changing the working set
The second test ran three encrypted variants in 18 rotated blocks. Each process issued five sets of 4,000 gets without an intervening purge. It warmed the newest 256 records, directed 90% of reads there and 10% across the entire file, switched to uniform random access, then returned to the recent records for two phases. The recent set is synthetic. Each series uses a fixed seed. Latencies are specific to this Mac.

== Regression evidence
All six general providers passed, including the 36 RC3 trials. The general NuttX simulator changed and reopened an encrypted file beyond 2 GiB with 1,500,120 rows and the host verified it. The separate bounded simulator exercised rollback at the dirty limit, cache growth, purge, reopen, trim and regrowth. Host checks included corrupted metadata, interrupted root publication, failed flush, checked release, key revocation and address and undefined behavior sanitizers.

Synthetic cache tests started with 16 and 32 slots. They covered second chances, reuse of invalid slots, normal CLOCK at the periodic exception, all slots recently referenced branches and zeroed cache blocks on purge. Both Cortex-M builds still emitted a 384 KiB section. The general regression ran before the final bounded-only tuning. The bounded simulator and its host recovery tests ran again afterward. The general tree produced identical preprocessed C before and after the change in the tested framed configuration.
