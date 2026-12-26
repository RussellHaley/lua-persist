#import "style.typ": *
#show: template.with("Storage comparison")
= Seven paths through the phone workload
The fastest aggregate in this host run was LuaPersist on LMDB. The LZ4 tree finished the bulk run in 166.8 ms and used 702 KiB on disk. Direct SQLite from C finished in 190.9 ms and used 1,312 KiB. C SQL remained faster for each type of read shown below. LZ4 used 4.14 MiB peak process memory compared with 2.80 MiB for C SQL.

== Bulk inserts and compact durable jobs
#include "compare-bulk.typ"

== Original API calls on the current build
#include "compare-compare.typ"

Total is the median sum of ten timed phases in milliseconds. Other latency columns show median per-trial p50 in microseconds. Put 25 inserts a message batch. Get reads one message. Phone uses the contact index. Last 20 reads full records. Edit changes one read flag. File is final logical length in KiB.

The two runs use the same workload, including reopen and verification. Only LuaPersist calls change in the bulk run. The controls also moved between runs, so small differences across tables cannot be attributed to API changes. Compare paths within each table. Prepared SQL owns a relational schema and custom queue. LuaPersist also implements generic records, revisions, indexes and reaction bookkeeping.

#pagebreak()
= Working memory and scope
#include "compare-memory.typ"

Peak process RSS includes libraries, VM, mapped pages touched and host overhead. Lua and SQLite are allocator peaks. Zero means the resource is absent or inapplicable. Transform workspace and dirty pages are partial counters for the native tree. They exclude the tree handle and cache. These columns cannot be added to reconstruct process memory. LMDB uses a 256 MiB benchmark map. Virtual reservation and resident memory are separate quantities.

== What ran
Each seven-way pass rotates seven fresh processes per path through all positions on the host. It inserts 1,000 contacts, 10,000 messages and 1,000 jobs in batches of 25. It times 500 primary reads, 300 indexed contact lookups, 100 latest-message windows and 100 projected windows, then 100 edits, 50 enqueues and 50 reaction dispatches. Reopen and final verification fall outside measured totals. The 64 repeated bodies of 96 bytes favor compression. These runs use the installed host Lua 5.5.1 and the project's lean SQLite build.

The deletion study uses a separate instrumented host build of the phone project's Lua 5.4.8 with generational collection. It ran 55 configurations per pattern across eight randomized orders, or 880 fresh processes. Every process creates the same 1,200 indexed messages in batches of 20, using the earlier reclamation fixture of 32 repeated 624-byte bodies. Each body contains 384 deterministic pseudo-random bytes and 240 repetitive bytes. A deletion run covers 60 transaction scopes. The purge keeps IDs 121–240. The scattered pattern keeps even IDs. All runs reopen and verify the expected contents. Encrypted runs use fresh disposable keys.

#note[These are host comparisons. The two workloads use different fixtures and runtime versions. Neither predicts flash endurance, hardware AES cost or board latency.]

#pagebreak()
= Purge of 90% of messages
#include "compare-purge.typ"

Seed, Delete and Final are logical file lengths in KiB after insertion, deletion and optional maintenance. Del and Idle are phase medians in ms. I/O is issued writes across both phases in KiB. It includes SQLite journal writes. RSS is peak process memory in MiB. Dashes mark unavailable measurements or skipped work. Native rows enable merging and idle work. PLAIN uses compact records on ordinary pages. AES alone uses encrypted frames without compression.

For the purge the median total, computed per trial, was 11.54 ms for LMDB, 13.24 ms for LZ4, 14.13 ms for LZ4 with AES and 18.24 ms for C SQL with incremental vacuum. The LMDB result is a separate 176 KiB copy. The LZ4 tree finished at 56.25 KiB in place and issued 398 KiB of writes. Direct C SQL reached 100 KiB and issued 4,794 KiB.

#pagebreak()
= Scattered deletion of 50%
#include "compare-scattered.typ"

The LZ4 tree took 21.71 ms including idle work and finished at 273 KiB. C SQL with incremental vacuum took 14.87 ms and stayed at 828 KiB. The LMDB copy finished at 944 KiB. Zstd with AES produced 266.75 KiB with both native policies. File size depends on allocation granularity, page fill and compressibility.

== Maintenance semantics
The SQLite controls without “inc” retain reusable pages. The incremental cases enable incremental auto-vacuum before schema creation. The harness closes the writer and times a maintenance connection running one unrestricted incremental vacuum. This can release whole free pages while leaving partial pages in place. Separate full VACUUM probes on both patterns returned SQLite error 7 under the existing 256 KiB SQLite heap ceiling. Those failed probes are excluded from the timings.

LMDB maintenance measures reopening the source and producing a compact copy. It excludes switching files, replacing the source and removing the original. Both files coexist. The harness verifies the copy and does not measure LMDB write traffic. Native work runs through the open handle with a four-leaf budget and one-byte trim threshold. The owner can yield between steps.

#pagebreak()
= Memory during deletion and maintenance
D and I identify deletion and idle phases. Figures are KiB of peak requested heap by allocator. A dash means absent, uninstrumented or no idle phase.
== Purge
#include "compare-purge-mem.typ"
== Scattered
#include "compare-scattered-mem.typ"

#pagebreak()
= Independent native policies
Off, Merge, Idle and Both report final KiB. Off retains automatic suffix trimming. Idle ms and Both ms are median total time including foreground deletes and maintenance for those two policies.
== Purge
#include "compare-purge-policies.typ"
== Scattered
#include "compare-scattered-policies.typ"

Tree allocation counters cover the handle, dirty pages, frame buffers and directly allocated LZ4 state. These exclude stack, mapped memory and internals of external libraries such as Zstd and OpenSSL. RSS captures process-level effects. Tree counters alone understate the cost of these libraries. Idle-phase Lua peaks include existing live allocations.

#pagebreak()
= Serialization and purge
#include "compare-purge-codecs.typ"

Each backend uses the same logical rows and index. Classic uses the original key and record layout. Legacy retains generic encoding under binary keys. The other three use binary keys with MessagePack, CBOR or schema-directed compact encoding. The tree here uses uncompressed 4 KiB pages with both policies. SQLite uses incremental vacuum. LMDB reports a new copy. Sizes are KiB and phase times are ms. RSS is MiB.

Compact values do not guarantee the smallest file. For this particular body size, page splits and packing produce a larger seeded plain tree with compact encoding than with CBOR or MessagePack. The relative order changes after reclamation.

#pagebreak()
= Serialization and scattered deletion
#include "compare-scattered-codecs.typ"

== Reproduction
Run `make compare` using the study toolchain. The two seven-path passes write `build/seven/compare.csv` and `build/seven/bulk.csv`. Deletion phases are in `build/compare/trials.csv`. Group by trial, pattern, backend, codec, mode and policy. Sum phase times within a trial before taking the median. RSS repeats across phases. The two full vacuum probes write separate logs. Run `python3 scripts/compare-results.py` to regenerate tables from the CSVs.

The comparison harness uses private temporary databases, prepared SQL bindings shared by C and Lua, and the existing benchmark-only LMDB map setting. It makes no changes to production provider settings or the phone filesystem.
