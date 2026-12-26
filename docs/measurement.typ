#import "style.typ": *
#show: template.with("Storage measurements")
= Measurement protocol

Compare the same LuaPersist transaction, codec, query and reaction code through two ordered providers. The control uses SQLite with prepared statements over a WITHOUT ROWID key/value table. The experiment uses a copy-on-write B+ tree. On the Mac, a third variant maps the same tree read-only.

#table(columns:(1fr,2.4fr),
  [*Dimension*],[*Method*],
  [Simulator],[Private NuttX build, Lua 5.4, hostfs and host monotonic time. No changes to the phone simulator binaries.],
  [Host],[macOS Lua 5.5. The mapped variant uses read-only shared mappings, copies pages into a cache and remaps after publication.],
  [Storage],[4096-byte pages, one owner, a 16-page tree read cache and a 64 KiB SQLite cache target. SQLite uses the phone VFS, rollback DELETE journal, FULL synchronization and a 256 KiB managed heap ceiling.],
  [Dataset],[Base trials insert 1,000 contacts, 10,000 messages with 96-byte bodies and 1,000 job records. Large host trials use 10,000, 100,000 and 100,000 respectively.],
  [Sampling],[Three fresh databases per mode. Alternate execution order. Seed 25 records per commit. Every job batch schedules one durable local reaction and drains it. Reopen before testing reads.],
  [Work],[500 dispersed message lookups, 300 phone-index lookups, 100 ordered windows of 20 messages, 100 single read-flag updates, 50 individual enqueues and 50 individual reaction commits.],
  [Counters],[Time includes Lua execution. Bytes count successful test writes to the VFS or tree file, including journal traffic. Sync counts include directory calls. Neither count measures physical media traffic.],
)
== Interpretation
The workload checks returned IDs, order, counts and recovery. The providers have different recovery mechanisms. The tree checksums pages and rebuilds an allocation map on open. SQLite can defer verification. Both operate through the host filesystem. The separate five-way report compares direct SQL with LuaPersist on the Mac. Neither study measures the native handset.

#include "trials.typ"
#pagebreak()
= What to do with these results

#note[*Keep SQLite as the working control.* The new provider demonstrates fewer issued write bytes on this trace. It has yet to establish an overall performance or capacity advantage.]

== Read path
The tree seeks from the root for each cursor step, checks page integrity on cache fills and walks variable-width entries. A mapped host file still incurs cache copies and search work. On NuttX, profile cursor traversal and record decoding before pursuing lower-level mapping. A cursor that retains its path for one read transaction and page slots supporting binary search are the first experiments to try.

== Write path
Append-oriented splits reduced unused space in the growing key ranges. Skipping unchanged index entries reduced update work in both implementations. The final numbers use both changes. The tree writes full pages and publishes an alternate descriptor, while SQLite uses the phone rollback-journal configuration. A flash translation layer, erase geometry and wear levelling can change the physical cost substantially.

== Capacity and recovery
Both expanded workloads exceed the nominal 16 MiB shared NOR. Set a storage quota, plan retention and qualify any additional storage separately. Measure startup with cold media. A future tree can persist allocation metadata or rebuild it incrementally if recovery still protects both live generations.

== Limits of the comparison
These runs use synthetic local data, one owner, no encryption, no crash during timing and no concurrency. The base queue peaks at 50 undelivered jobs. The expanded set is 100,000 job records processed in batches, not a queue of 100,000 pending reactions. The trial CSVs contain per-operation sample counts, totals, p50, p95, maxima, storage counters and file size. Values describe one development machine.

== Runtime identity
The measured arm64 Mac ran Lua 5.5.1. The NuttX simulator ran Lua 5.4.8. Both used SQLite 3.55.0. NuttX revision `4268617f28ad` and apps revision `3c772ea35b92` were staged under the private build directory.

The simulator reported `math.maxinteger` of 9,223,372,036,854,775,807. Its configuration selects `CONFIG_INTERPRETERS_LUA_32BIT` while the apps Makefile checks the plural `CONFIG_INTERPRETERS_LUA_32BITS`. The measured interpreter uses 64-bit integers. A separate `make lua32` build on the host verified 32-bit Lua integers and numbers and passed contract, model, limits and journal checks for both engines. Host pointers remain 64-bit. Repeat timing on a target build with verified widths.
