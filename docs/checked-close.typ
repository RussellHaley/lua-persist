#import "style.typ": *
#show: template.with("Checked native shutdown",version:"LPS3")
= One final storage check
#note[Use `syncAndClose()` before reopening an inactive native generation for verification. A failure stops publication. A success covers one store only. Both archived handset builds predate this API.]

== Encrypted LPS3 on the Mac
#table(columns:(2.45fr,1fr,1fr,1fr),align:(left,right,right,right),
[*Median metric*],[*Prior SDK*],[*Ordinary*],[*Checked*],
[Close after edits, µs],[63.52],[64.15],[64.92],
[Close after verification, p50 µs],[49.33],[49.56],[49.58],
[Close after verification, p95 µs],[50.90],[50.83],[51.92],
[Reopen and verify 100 edits, µs],[165.29],[163.98],[166.34],
[Mixed operations, ms],[45.89],[45.46],[45.76],
[Scattered get, p50 µs],[3.00],[3.04],[3.04],
[Single update, p50 µs],[142.96],[140.52],[142.17],
[Native peak, KiB],[1,134.17],[1,134.17],[1,134.17],
[Lua heap peak, KiB],[484.09],[482.70],[485.88],
[Process peak RSS, KiB],[7,336],[7,312],[7,360],
[Logical file, KiB],[2,985.5],[2,985.5],[2,985.5],
[Host allocation, KiB],[4,008],[4,008],[4,008],
[Issued writes for 100 edits, KiB],[860],[860],[860])

The first column uses the original implementation. The last two use the updated SDK with ordinary and checked close. Against the original, checked shutdown added 0.25 µs to the median verification close and 1.40 µs after edits. The post-edit ranges overlap at 58.00–71.71 µs and 59.54–71.46 µs. Across matched blocks the median checked difference from ordinary verification close was +0.36 µs. Small timing and RSS changes fall within host variability. Do not infer a read or write speedup.

The 100 edits issued 200 synchronization calls in every arm. Each checked file close adds one fsync and no database payload. The test files had already been synchronized at commit. Qualify dirty media and actual controller latency separately. The RSS includes Lua, native allocations, libraries and runtime overhead. These peaks cannot be added together.

#pagebreak()
= Measurement and recovery
== Workload
Each of 30 blocks ran all three variants in a fresh process per variant. All six orders ran five times. Each run copied the same 100,000-row fixture with binary layout, a timestamp index, LZ4 and AES-256-GCM through the OpenSSL test issuer. The adaptive cache ceiling was 256 pages. Four phases of 4,000 point reads covered the recent window, repeat, scattered and return traffic. The final phase made 100 individual committed edits. Mixed time sums operation durations and excludes shutdown.

Before the first close each run reduced the cache to 16 pages and checked all 100 edits. Then it reopened, checked those edits and closed 50 times. Reopen includes schema registration and verification. Close includes cleanup. The report takes medians across runs, including the median of within-run percentiles. Final file stats showed 2,988 KiB allocated in four runs per variant and 4,008 KiB in the other 26. Logical size was constant. Issued bytes measure the engine's writes, excluding filesystem and controller amplification.

== Failure evidence
The host checked active reads and writes, pending work, unsupported providers, request isolation, revocation, uncertain commits, failed device flush, partition reuse and closed handles. The file fixture skipped sync on injected failure and reported delayed release errors after actual cleanup. It exercised masks 1, 4 and 5 on encrypted files and all seven combinations on mapped files. These tests simulate error reporting. They cannot reproduce every kernel failure.

Interrupted copies resumed on both sides of the root publication boundary. The test rejected invalid links and exercised final sync, close and combined failures on the verified destination. The original source stayed byte-identical. Fresh verification succeeded. No handset selector was published in this test.

The six-provider regression, 36 RC3 runs, fault and recovery suites and address and undefined behavior sanitizer checks passed. The NuttX simulator updated and reopened an encrypted 2,709,633,536-byte store with 1,500,120 rows using checked shutdown. The host verified the change. Physical power interruption remains untested.

== Reproduce from the SDK root
```sh
bash scripts/tune-check.sh
python3 scripts/checked.py
LP_SANITIZE=1 UBSAN_OPTIONS=halt_on_error=1 python3 scripts/checked.py
python3 scripts/checked.py bench
```
The benchmark reconstructs the earlier SDK with `spec/checked/base.patch` and writes `mixed.csv` and `close.csv` under `build/checked`. See the developer guide for rejection and failure handling.
