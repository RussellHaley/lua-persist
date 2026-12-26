#import "style.typ": *
#show: template.with("Lua memory and collection")
= Allocation and retention
The benchmark uses a private copy of the phone project's Lua 5.4.8 interpreter, built for the Mac host. The allocator records every successful growth request, including increases in an existing block. Five buckets separate growth through 32, 64, 128 and 512 bytes and larger requests. Summed growth measures churn. Peak records concurrently requested Lua bytes. RSS covers the process, including native libraries and instrumentation.

Hooks around the runtime's collection step and full-collection entry points measure elapsed pauses and thread CPU time. Timing probes add overhead. The harness stops tracking before two forced full collections at the end. Retained memory is the remaining Lua heap with the database open. Validation follows measurement. No forced collection occurs during the timed workload.

The primary workload repeats the seven-path LZ4 fixture including 10,000 messages and durable jobs. The observer fixture uses 500 messages, 20-row windows and 0, 1, 4 or 8 simultaneous subscriptions. Half the 100 edits affect a visible row. Every callback verifies the exact change type. Five fresh processes run per case. Results use medians across those processes.

== Cumulative results
#include "memory-steps.typ"

MiB counts total allocation growth. Requests counts growth events. Peak and Kept are KiB. GC ms measures collector CPU. Time ms sums timed operations and excludes opens, setup and verification. Collector counters also capture setup through the end of timed work. Their time windows differ.

#note[The combined changes reduced allocation growth by 33%, collector CPU by 41% and peak Lua heap by 21%. Retained memory increased by 4.2 KiB. The generational configuration reduced typical pauses, with longer outliers.]

#pagebreak()
= Costs by operation
== Cumulative bytes allocated per operation
#include "memory-steps-cost.typ"

Empty wraps a no-op internal read. Phone builds and executes an indexed equality query. Snapshot reads the latest 20 messages. The last column includes one single-row update and dispatch with eight subscriptions on a shared window. The final row adds generational collection. Requests may rise under more frequent collection as Lua resizes internal tables.

== Workload detail
#include "memory-sources.typ"

Each before and final pair gives average allocation growth per operation and median latency. Contacts, messages and jobs run in groups of 25. Jobs includes the receipt. Lookups, individual updates and reaction jobs have separate timing groups.

The largest remaining source of allocation traffic is bulk message insertion. At 33.76 KiB per batch across 400 batches, it accounts for roughly 13.2 MiB. Jobs allocate more per batch and improved least. Retained size is a separate issue. The runtime and loaded library continue to occupy memory even when no rows are being returned.

#pagebreak()
= One change at a time
For each row below, only the named change is present relative to the original baseline. The first change is shared with the cumulative experiment. The isolated snapshot path also needs the compact-schema marker. No earlier execution optimizations are enabled there.
#include "memory-solo.typ"
#include "memory-solo-cost.typ"

The methods change shares transaction functions, retaining a fresh identity for every handle. Comparison uses scalar equality for validated compact records and retains only final presence for event planning. Coroutine savings apply to internal reads from a non-yieldable context. User callbacks and transaction bodies keep their suspension guards.

Queries share collection metadata and predicate objects. Snapshot changes compare compact payloads, skip intermediate tables and avoid building item lists for collections with no reactions. The collector-only control switches the original library to generational mode. Gains interact, so the individual savings cannot simply be added. For example, the compact flag expands copies of the old query table until the structural sharing change is applied.

== Distribution of request sizes
#include "memory-bins.typ"

Columns count positive growth requests in byte ranges. For reallocations, only the increase counts. Each cell is a separate median, so totals may differ slightly. Code only includes the first five changes. The largest declines are among small and medium requests.

#pagebreak()
= Observable windows
#include "memory-watch.typ"

The first two columns after the subscription count show allocated bytes per update and dispatch. The time columns are medians for that operation. Kept is the final retained heap in KiB after collection. The eight-distinct control constructs separate query objects with the same logical results.

Sharing one window across eight subscriptions reduced allocation per edit and dispatch by 88%. Distinct objects still saved about 75%. A standalone snapshot fell from 39,657 to 5,639 bytes. The window is still enumerated to preserve correct ordering and membership when inserts, deletes or edits move rows across its boundary.

== What is shared
The common snapshot belongs to one dispatch and one eligible query identity. A subscriber keeps its own prior state, callback and event. Its callback may mutate an event without changing another subscriber's results. Filters and functional projections are excluded from sharing. An application should retain the query object when several components intentionally observe the same window.

== What is retained
The optimized native workload held 189.8 KiB of Lua memory after two full collections, compared with 185.6 KiB before. Sharing methods, schema markers and the extra code have a standing cost. The high-water RSS was 3,536 KiB versus 3,632 KiB originally. RSS includes the interpreter, executable, resident pages, codecs, native tree and measurement buffers. Allocator bookkeeping and fragmentation are outside the Lua request counter.

#note[The observer experiment uses a single application data model. Real contact images, device drivers, app state and UI caches are outside this allocation profile. A Lua heap high-water measurement is only one part of the device RAM budget.]

#pagebreak()
= Choosing a collection policy
#include "memory-gc.typ"

Peak is KiB. Steps counts measured collector entries, including full collection calls during the measured interval. Pause columns give the median across trials of each run's p95 and maximum elapsed time. The longest individual observed generational pause was about 141 µs. Baseline reached 89 µs. A low p95 does not guarantee a bounded worst case.

#table(columns:(1fr,3fr),
 [*Policy*],[*Lua 5.4.8 settings*],
 [default / inc],[Fresh embedded VM, or explicitly select incremental defaults.],
 [gen],[Generational defaults. Selected for the dedicated NuttX test VM.],
 [smallgen],[Generational minor multiplier 10 and major multiplier 75.],
 [tight],[Incremental pause 140, step multiplier 200, step size 13.],
 [lean],[Incremental pause 120, step multiplier 300, step size 13.],
 [low],[Incremental pause 110, step multiplier 200, step size 12.],
)

Generational defaults used the least median GC CPU. The lean setting met the 300 KiB target in three of five trials and exceeded 332 KiB in two. Its CPU cost was more than twice that of generational mode. The low setting cost 19.93 ms of collector CPU. The library never sets a process-wide policy on import. The dedicated simulator can be measured with other settings before deployment.

== Reproduction
The delivered study contains 540 fresh processes across baseline, successive revisions, standalone controls and policy runs. Run `make memory` from the matching source bundle. See the developer guide for archive layout and interpretation. The exercise uses Lua 5.4.8 on an Apple M4 Max. Earlier Lua 5.5 measurements used a different VM. The NuttX simulator and 32-bit Lua runs are correctness checks. Board-level RAM usage, GC stalls and energy still need device measurements.
