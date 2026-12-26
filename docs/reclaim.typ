#import "style.typ": *
#show: template.with("Tree reclamation")
= Reclaiming space after deletion
The existing engine can reuse free physical units and trim a free suffix. Empty leaves remain reachable, so the allocator cannot reuse their units. Two optional policies address this at different times. A foreground merge checks adjacent leaf siblings after a deletion. Idle maintenance examines existing sparse leaves and relocates data using copy-on-write publication. Both must preserve sorted keys, indexes, the journal and the previous recovery generation.

The experiment separates four cases on identical input. The control uses tail trimming alone. The foreground and idle cases enable one policy each. The combined case measures interaction. File length, live data, reserved recovery space, allocator demand, memory peaks and write volume are tracked separately.

== LZ4 frames
#include "reclaim-lz4.typ"

File, live data and total issued writes are in KiB. Del and idle measure elapsed phase totals in milliseconds. The p95 column measures one maintenance call in microseconds. Syncs include publication and trimming. Dashes identify cases without idle work.

#note[On the 90% purge, foreground merging released about 60% of live allocation but left the same file length. Combining it with idle work returned about 91% of the control file to the filesystem. The two policies together needed 133 syncs compared with 326 for idle maintenance alone.]

For scattered deletes, merging alone increased LZ4 writes by about 7% and left a slightly larger file. Combined maintenance saved 375.5 KiB of disk relative to control but issued another 377.8 KiB of writes. Retaining reusable space can be preferable when the application will refill it soon.

#pagebreak()
= Classic pages and workload design
#include "reclaim-classic.typ"

Classic storage uses 4 KiB units. Every empty leaf still held a whole page in the control. LZ4 can encode an empty leaf in one 256-byte sector. Merging therefore produced a larger reduction in live storage for classic files. Either format can retain holes below the last protected page.

== Conditions
Each process creates a fresh store of 1,200 messages with a unique integer stamp index. Each 624-byte body contains 384 deterministic pseudo-random bytes and 240 bytes of repeated text. The initial file lengths were 1,672 KiB for classic and 647 KiB for LZ4. Purge keeps IDs 121 through 240. Half keeps the even IDs. Both use the same sequence of 60 transaction scopes spanning 20 candidate IDs apiece, including empty scopes. Post-restart checks verify the revision, every primary ID, body and surviving index lookup.

The control uses the same binary with both policies off. Each policy runs eight times per storage format and pattern. Order rotates each trial, giving 128 fresh processes. The allocator uses the existing first-fit placement. A one-byte trim threshold makes small opportunities visible. The idle budget is four leaf visits per call. Phase medians exclude seeding and verification. Per-call p95 is the median of trial percentiles. Short passes have few calls, so a single sync can dominate their p95.

The benchmark runs on a Mac with Lua 5.4.8, generational collection and host filesystem synchronization. Device-specific latency, energy and physical flash traffic require board measurements. Issued writes include data pages and descriptors. Truncation changes file length independently of that counter.

== Reproduce
Run `make reclaim` after configuring the study dependencies. The benchmark writes `build/reclaim/results.csv`. The delete row captures the state before idle work. The idle row records its own incremental costs and the final state. Regenerate tables with `python3 scripts/reclaim.py --tables`. Run `make verify`, `make lua32` and `make seven-check` for regression and interruption tests.

#pagebreak()
= Memory
D and I denote deletion and idle phases. The native and Lua columns are independent peaks in KiB. Kept is the open Lua heap after two full collections. RSS is the whole process high-water mark in MiB.

== LZ4 frames
#include "reclaim-lz4-mem.typ"

== Classic pages
#include "reclaim-classic-mem.typ"

The native instrument counts requested live bytes for the tree, its dirty pages, frame buffers and LZ4 state. It excludes allocator headers, stacks, OS cache, Lua and external library internals. The new per-handle bookkeeping adds 344 bytes on this host even with both options disabled. The two peaks may occur at different times. Adding them would not measure a simultaneous high-water mark.

None of the measured idle phases requested additional Lua allocation. The reported Lua peak still includes live data carried into the phase. The LZ4 purge showed different Lua peaks even between control and idle-only deletes. Collection timing affects that figure. Retained Lua memory was approximately 177.5 KiB across policies. This workload uses source modules and a different fixture from the earlier working-set study.

== Cortex-M33 static stack check
Reusing the sibling buffer reduced the sum of the compiler's idle visit and join frames from 8,384 to 4,288 bytes. The final join uses 56 bytes and the idle visit uses 4,232. This is a partial call path. Size the worker stack using the full I/O, transform and Lua call chain and verify high-water marks on hardware.

#pagebreak()
= Deployment and recovery
Enable foreground merging first for repeated large purges. Schedule bounded idle work after deletion bursts when filesystem capacity is valuable. Let the OS return to foreground work between calls. For steady replacement workloads, measure reuse before enabling frequent compaction. The step count limits tree traversal work. Filesystem sync latency can still exceed a UI time budget.

== What survives a restart
Physical maintenance uses the same copy-on-write allocator, protected descriptor slots and synchronization protocol as user writes. It advances the physical generation while preserving the logical revision. Discarded pages stay protected until the corresponding recovery generation expires. An interrupted pass resumes from a fresh scan on the next open. Earlier committed steps remain valid.

Host tests interrupt the writer after page sync and after descriptor sync in classic, LZ4 and encrypted LZ4 modes. A separate disposable-file test damages the latest unsealed descriptor following a merge, then verifies all original records through the older root. Other cases exercise rollback, intervening application writes, deep trees with long keys, model checks, indexed reinsertion, durable queued work and repeated completion. Simulator checks exercise the public API with a smaller fixture.

== Limits
Merges stay within one parent. Internal siblings are not redistributed. Single-child roots collapse when the surviving child is staged. An extra relocation sweep runs only when the first scan reduced live unit count. The result can still contain holes or be larger than the minimum possible size. Copy-on-write maintenance needs spare allocation space and can fail at a hard cap. A full rebuild, raw-flash erasure and concurrent background writers remain outside this design.
