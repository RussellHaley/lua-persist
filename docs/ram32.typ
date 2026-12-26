#import "style.typ": *
#show: template.with("Internal SRAM and read cost", version:"LPS3")
= Native memory changes
#note[The 32-page configuration is opt-in. Extended clearing applies to native page purges in the current SDK. The handset pin remains unchanged. A live Lua record is still readable by its holder after purge and close.]

== Encrypted LPS3 on the Mac
#table(columns:(1.65fr,1fr,1fr,1fr,1fr,1fr),
[*Build*],[*Mixed ms*],[*Purge µs*],[*Tree KiB*],[*Lua KiB*],[*RSS MiB*],
[Previous 256],[46.03],[188.63],[1,114.1],[486.8],[6.94],
[Clearing only],[45.20],[191.85],[1,114.1],[474.0],[6.92],
[Cache cap only],[64.39],[34.96],[204.9],[482.4],[5.84],
[Pool only],[62.31],[34.65],[202.8],[487.4],[6.00],
[Pool + clearing],[62.83],[38.94],[202.8],[484.9],[5.97],
[Read prototype],[59.91],[38.77],[202.8],[485.3],[5.97])

Clearing added about 3.2 µs to the median purge at the larger ceiling and 4.3 µs with the pool. The small variation in mixed time at the larger ceiling is inconclusive. Capping the cache accounts for most of the read penalty. The combined build used 81.8% less peak live native allocation and took 36.5% longer than the prior build. The board must still reserve the entire 384 KiB. The combined test's Lua heap reached 485 KiB, bringing the two budgets to roughly 869 KiB before stack, allocator overhead and other services.

== What was measured
Each of 24 rotated blocks ran six fresh processes against copies of the same 100,000-row binary fixture with a timestamp index, AES-256-GCM through a disposable key reference and LZ4. The baseline has a 256-page ceiling and original purge. The cap control has a 32-page ceiling on the original heap. Pool only restores the previous purge in a staged build. The prototype changes eviction in the combined build. Every run reopened and verified its edits.

Mixed time sums four phases of 4,000 primary gets and 100 individually committed updates, including five separately timed purges. Extra random, sequential and indexed controls ran before edits with their own purges outside that total. All builds issued 860 KiB of edits and finished at 2,986.5 KiB logical size. Component peaks through edits overlap process RSS. Reservation and live allocation differ. Shutdown, pool initialization and seed creation are outside the timed total.

#pagebreak()
= Read latency
#table(columns:(1.6fr,1fr,1fr,1fr,1fr,1fr),
[*Build*],[*Repeat*],[*Stride*],[*Random*],[*Index*],[*Edit*],
[Previous 256],[1.04],[2.88],[2.83],[9.96],[138.77],
[Clearing only],[1.04],[2.79],[2.79],[9.75],[140.35],
[Cache cap only],[2.38],[5.92],[5.33],[9.94],[135.98],
[Pool only],[2.29],[5.67],[5.17],[9.69],[137.40],
[Pool + clearing],[2.29],[5.67],[5.17],[9.77],[137.54],
[Read prototype],[2.29],[5.48],[2.79],[9.65],[140.31])

Latencies are medians of within-run p50 values in microseconds. Repeat revisits recent IDs after purge. Stride advances 7,919 IDs modulo the fixture size. Random uses a separate repeatable uniform sequence. Index selects a single row by timestamp. A sequential get took about 0.96 µs in every arm.

== Original eviction experiment
The prototype gives internal branch pages extra chances to remain cached during leaf churn. It periodically relaxes that preference and bounds the scan. Against the combined profile, uniform random page loads fell from 6,321 to 4,677. Median random get fell 46%, while elapsed time for all 4,000 random gets fell 26% from 18.68 to 13.88 ms. The stride workload improved less. Loads fell from 8,000 to 6,654 and p95 fell from 7.08 to 6.81 µs. Mixed time improved 4.7%. The subsequent 32-page SDK build adopted a version that backs off when leaf pages are reused. See `branch-cache.typ` for new measurements, including a change of working set. Physical device latency remains unqualified.

== Verification and limits
The six-provider regressions, 36 RC3 trials, recovery and checked-close tests passed. The profile exercised competing opens, admission limits, rollback, cache growth, purge, release, device flush errors, invalidation, corrupted metadata and interruptions before and after root publication. Host sanitizer tests passed. The isolated NuttX profile passed the pool and shrink/reopen tests. The general build also updated and reopened a 1,500,120-row file beyond 2 GiB.

M33 and M55 cross-builds emitted a 512-byte-aligned 384 KiB section. Synthetic links admitted 384 KiB and rejected 383 KiB. No physical memory isolation, DMA restriction or resistance to live monitoring was demonstrated. See the developer guide for integration and `hardware-isolation.typ` for board qualification.
