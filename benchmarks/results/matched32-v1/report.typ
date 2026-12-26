#import "style.typ": *
#show: template.with("Seven storage paths", version:"LPS3   /   32 pages")
#set table(inset:5pt)
#show table: set text(size:9.8pt)
#let latency = [*Single operations in µs.* Stride visits 500 dispersed IDs. Random uses 4,000 identical pseudo-random IDs. P95 is the random latency at the 95th percentile. All-4k is elapsed time for those 4,000 gets in *ms*. Phone uses an indexed number. Edit commits one message flag change.]
#let memory = [Total is the median sum of eleven timed phases in *ms*. RSS is peak process memory in *MiB*. Lua, SQL and Tree are peak live allocator measurements in *KiB*. Disk is final logical database length in *MiB*. Components overlap RSS. A dash means the component is absent or unmeasured.]
= 100,000 messages
#note[#include "finding.typ"]
#latency
#include "large.typ"
#memory

== Interpreting the result
The large workload includes 10,000 contacts and 100,000 jobs. Bulk loads and durable job processing dominate total time. For a single lookup, compare Stride and Random. For sustained reads, All-4k includes the slower lookups that a median alone hides. The encrypted row includes LZ4 and AES-256-GCM. The other six rows use plaintext storage.
#pagebreak()
= 10,000 messages
#note[Encrypted LuaPersist and C SQLite both returned a typical random message in 2.875 µs. The entire sequence took 12.14 ms and 11.73 ms respectively. The latest 20 messages took 9.50 µs and 4.38 µs.]
#latency
#include "base.typ"
#memory

== What fits in RAM
The small workload includes 1,000 contacts and 1,000 jobs. Encrypted LuaPersist used 660.5 KiB of database space versus 1,312 KiB for C SQLite. The Mac process includes OpenSSL, Lua and system overhead. The bounded engine reserves 384 KiB for one native owner even when its live allocation peak is smaller. Budget the full pool separately from Lua, the worker stack and the crypto provider on device.
#pagebreak()
= Writes, windows and job processing
The first table for each size gives the median time in µs to insert 25 contacts, messages or jobs, fetch 20 complete newest messages or fetch the same 20 peer IDs. A job batch includes processing its pending work. Enqueue and React are µs per durable job or dispatch. Low and High are the fastest and slowest observed totals in ms. Core excludes the new random phase from the sum. The random reads can still affect the cache state of later phases.
== 100,000 messages
#include "large-more.typ"
#pagebreak()
= Smaller writes and test method
== 10,000 messages
#include "base-more.typ"
== Matched controls
The host ran seven rotated trials per engine per size, with a fresh process and store each time. All paths loaded the same 64 repeated 96-byte bodies, indexed phone and timestamp fields and processed the same queue. Repetition favors compression. The C and Lua SQLite paths used prepared relational statements, full synchronous commits, a 64 KiB cache setting and a 256 KiB heap limit. LuaPersist provides general record handling, revisions and durable reactions.

After bulk insertion and reopen each process checked 500 stride gets, 300 indexed contact lookups, 100 full windows, 100 peer windows and 4,000 random gets. Then it made 100 updates, enqueued 50 jobs and dispatched 50 after reopen. Startup, shutdown, reopen and final verification were outside the total. Each trial checked persisted results and counts. Operation results are medians of trial p50 or p95 values.

The host was an Apple M4 Max with Lua 5.5.1. Encrypted runs used a disposable key and the host test pool. Each open checked a 32-page ceiling and 34 dirty pages. The other native configurations retain the general build's 16-page default. Different layouts, cache budgets and cryptography make this a comparison of complete configurations. It cannot isolate encryption cost. LMDB's mapped working set contributes to RSS. Host timing does not predict STM32, eMMC or memory-card latency.
