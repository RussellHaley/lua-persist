#import "style.typ": *
#show: template.with("LuaPersist working set")
= Where the retained heap goes
The starting point is the previous memory study's final configuration. A second build tags each Lua allocation with the module or workload phase responsible for creating it. A resized block keeps its original tag. Each trial reconciles all live blocks with the allocator after two full collections, with the database still open. Shared strings belong to their first allocator. This measures allocation origin, not exclusive reachability. The diagnostic code changes the harness slightly, so timing and attribution totals can differ.

== Average retained KiB across five diagnostic runs
#include "footprint-owners.typ"

#note[About 112 KiB came from loading LuaPersist. The core, observation and query code account for about 66 KiB together. Another 32 KiB belongs to the harness and its test data. The VM includes standard libraries and registered native functions. The open workload includes live objects and shared infrastructure created after loading.]

Record editing and compatibility load on first use. Their zero reflects this workload. Applications that use those APIs pay their cost when first invoked. Stripping removes line data and local names from trusted modules. Retain matching sources for diagnostics. No change to collector policy or global module unloading is required.

#pagebreak()
= Independent experiments
Each row changes one area against the original implementation. MiB measures total growth requests including block expansion. Peak and kept are KiB of Lua heap. GC measures collector CPU time. Time sums measured operations and excludes startup, reopen and final checks. Results are medians of five fresh host processes.

#include "footprint-solo.typ"

== Cost per batch of 25
Allocation per batch divides phase growth by batch count. Latencies are medians of per-process medians. Job batches include dispatch. File length follows final close. RSS includes shared libraries, allocator effects and instrumentation.

#include "footprint-batches.typ"

Bulk fill reuses one application row and one encoder wrapper. Native staging passes eligible compact inserts and their integer index to the transaction directly. Both eliminate some of the same temporary objects. Adding their independent savings would overstate the combined effect.

Journal includes compact payloads and a flat defensive copy for callbacks. A one-item activity reaction consumed 230 bytes across its queue and chain values in the old encoding and 57 bytes in the new one. At 25 items the pair fell from 1,358 bytes to 177. This excludes keys and the common manifest. The final file grew by 4.5 KiB in this run. Page placement and free runs affect file length even after the queue drains.

Modules combines lazy loading and stripping. It produced the largest retained saving. The small changes in elapsed time for this factor alone are within the variation seen across runs.

#pagebreak()
= Combined results
#include "footprint-steps.typ"

The first six rows accumulate changes in order. The final source and stripped builds include the capacity API. The last row enables a 2 MiB limit and a 16 KiB trim threshold on the final stripped build. This predominantly growing workload measures the policy check. Actual truncation is tested separately.

#note[For deployments with matching bytecode, the final stripped configuration cut total allocation by about 52%, collector CPU by 47% and retained Lua heap by 24 KiB. Keeping source gives almost the same reduction in allocation traffic and retains about 188 KiB. Neither result alone determines the device RAM budget.]

== Reproduction
Run `make footprint` on the study host. The benchmark uses the project's Lua 5.4.8 with generational collection, binary schemas, the native LZ4 tree and a durable queue. Fixtures include 1,000 contacts, 10,000 messages and 1,000 jobs in batches of 25. It exercises 500 primary reads, 300 indexed lookups, 100 windows of 20 rows for each of two projections, 100 updates and a further 50 queued jobs across restart. Assertions validate data and reaction totals.

Each variant has a timing CSV and a separate owner CSV under `build/footprint`. Stages 0 through 4 are cumulative. Staging, journal and module controls use `native`, `journal` and `modules`. The lazy intermediate is `source`. Delivery builds use `current`, `release` and `trim`. Recreate the tables with `python3 scripts/footprint-results.py`.

Measurements use the Mac host and instrumented runtime. Shared timing noise limits conclusions from small differences. The native tree's fixed allocation map, page cache, dirty buffers, compression workspace and thread stacks are outside the Lua allocator. The NuttX simulator checks behavior. Hardware latency, flash wear and real power interruption remain unmeasured.

#pagebreak()
= Growth and reclamation
Native files extend as the allocator writes to new offsets. At open, the engine marks runs reachable through either recovery root. A commit writes new data, synchronizes it, publishes and synchronizes its root, then releases expired runs. At this point the engine can shorten a contiguous unused suffix. It preserves both descriptor slots. Mapped files drop their mapping before truncation and remap afterward.

== Delete and reuse experiment
The fixture inserts 60 rows of 700 pseudo-random bytes, deletes 59 in one transaction and updates the survivor eight times. It requests trimming at one allocation unit to expose even small opportunities. The table reports observed file lengths in KiB, live data, previous-only data and remaining reusable space. Two reserved slots account for the rest.

#table(columns:(1fr,auto,auto,auto,auto,auto),inset:4pt,
[Mode],[Peak],[Final],[Live],[Previous],[Reusable],
[Classic],[144],[136],[64],[8],[56],
[Mapped],[144],[136],[64],[8],[56],
[LZ4],[51],[50.25],[4],[0.5],[45.25],
[LZ4 with encryption],[51.75],[50.5],[4.25],[0.75],[45])

The limits test reopens with just one extra unit of headroom and forces an oversized transaction. After failure and restart only the survivor remains. A separate host test damages the latest descriptor in disposable classic, mapped and LZ4 files. All three recover the previous value. Sealed files retain their strict authentication policy. The encrypted fixture checks normal reopen and failure at the cap.

#note[The baseline in this study retained empty leaves and their boundaries. Most reclaimed space in this experiment was inside the file. The subsequent tree reclamation report measures optional leaf merging and idle compaction. Tail trimming provides no secure erasure guarantee.]

The native limits remain 32,768 units of 4,096 bytes in classic mode or 256 bytes in framed mode. Lower limits leave the fixed 32 KiB allocation map in RAM. Contiguous-run requirements and copy-on-write reserve can cause a write to fail before all free bytes are exhausted. SQLite and LMDB keep their existing provider policies.
