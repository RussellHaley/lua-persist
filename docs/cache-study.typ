#import "style.typ": *
#show: template.with("Adaptive page cache", version: "Encrypted native")
= A 256-page ceiling is the first hardware candidate
#note[The 100,000-record workload took 45.28 ms versus 80.36 ms originally. The 256-page path used 1,061 KiB of cache and reduced timed reads by 54.5%. Raising the ceiling to 2048 pages saved a further 0.28 ms and used about four times as much cache by the end.]

Keep 16 pages as the SDK default. Test 64 and 256 on hardware before assigning a shared PSRAM budget. At 256 pages the payload is 1 MiB plus 37 KiB for slot metadata. A 16 MiB design would spend about 6.5% of that capacity on equivalent slots. The first block is part of the owner.

== What changed independently
The allocator alone cost 0.8% in total elapsed time. Installing platform callbacks backed by the host heap cost 1.0% versus the original. The revised lookup and eviction policy at the same 16 pages saved 8.0%. Raising the revised cache ceiling from 16 to 256 saved another 38.8% relative to the revised 16-page run.

Repeated reads fell from 2.916 to 1.083 microseconds at p50. The repeat phase reached storage 113 times versus 4,801 originally. Wide reads still needed 4,025 requests. Individual updates moved from 147.334 to 150.042 microseconds at p50. This workload is read-heavy and supplies no evidence of a write speedup.

== What remains unmeasured
This is a Mac latency study. The NuttX simulator exercised correctness. A Cortex-M33 cross-build measured a tree owner of 106,836 bytes versus 105,716 previously. The native dirty page remains 4,120 bytes. Compile-time sizes omit allocator overhead, dynamic peaks and stack depth. No board PSRAM, STM hardware encryption, energy or physical-media timing was measured.

The cache contains plaintext after authentication. The physical memory policy must account for software access, external bus observation and power transitions. Cache purge cannot erase copies held by Lua or revoke a key. Treat hardware placement and authority revocation as deployment gates.

#pagebreak()
#include "cache-tables.typ"
#pagebreak()
= Experimental controls
Apple silicon, Lua 5.5.1, OpenSSL AES-256-GCM, compact records and LZ4. The original encrypted native implementation controls every comparison. All variants use the same Lua modules and identical copies of one disposable encrypted file. A different seed file on replay can change physical page layout. The original and allocator-only native sources are reconstructed from versioned deltas.

Each of nine rotations runs all nine variants in fresh processes with a different starting position. The seed contains 100,000 synthetic messages with a repeated text pattern and an indexed timestamp. Each run measures four series of 4,000 primary-key gets and 100 individually committed body updates. The first series traverses a permutation of the most recent 4,096 keys. Repeat uses the same sequence. Wide strides across the full set. Return revisits the first sequence. Value checks, seed, open verification, pressure relief and reopen validation are outside the measured intervals. First means first timed pass after open. The OS file cache was not flushed.

Totals sum individual timed calls within a trial before taking medians. Quartiles use inclusive interpolation. Operation percentiles report the median across trial percentiles. The 2048-page ceiling reached 1040 pages. End-of-run RSS and Lua counters are process high-water marks sampled before post-run checks. They overlap with native memory. A dash marks unavailable instrumentation. Zero placeholders for unavailable counters in the raw CSV are excluded from the summary.

== Verification and replay
From the matching SDK root, use the existing host dependencies, then run these commands. The benchmark reconstructs controls under build/cache. The report generator refreshes the tables. The interpretation describes the saved measurements.
```sh
bash scripts/native.sh
bash scripts/transforms.sh
bash scripts/cache-check.sh
python3 scripts/cache-study.py
python3 scripts/cache-results.py
typst compile docs/cache-study.typ build/cache/cache-study.pdf
```
Sanitizer tests covered allocation denial, release wiping, automatic decay, pressure, purge and regrowth. Tree, mapped and SQLite regressions passed. Tests covered interrupted commits, torn roots, journal replay, fixed media, wrong keys and encrypted reopen. The rebuilt NuttX study simulator passed the cache lifecycle test using Mbed TLS. Reproduce with `LP_STUDY=1 bash scripts/stage.sh` and `python3 scripts/cache-sim.py` in the existing simulator environment.
