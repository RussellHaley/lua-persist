#import "style.typ": *
#show: template.with("Write traffic and unread counts", version: "0.3 RC2")
= Keeping an inbox current
At a fixed 40 inserts per transaction, scattered activity times touch many independent leaves. The native tree publishes changed 4 KiB pages and their ancestors on each commit. Sorting a batch cannot change the set of existing leaves it touches. The study keeps transaction size, order, barriers and row payload constant.

== A smaller compound entry
The optional binary declaration `compact=true` replaces a repeated index name with a schema ordinal, shortens small integer components and uses the final five bytes of the key for integer primary lookup. String IDs keep their reference. This preserves byte order and mixed scalar boundaries. A schema mismatch fails on reopen. Build a separate verified copy to adopt it.

#note[At 100,000 rows the smaller index cut writes by 14.7% on plain pages and 0.7% on LZ4. It saved 29% and 17% of file space respectively. The independent count optimization reduced median count time from roughly 193 ms to 1.04 µs in both modes.]

== Bytes sent to storage
#include "cost-load.typ"

Index changes only the compound layout. Count adds only the transactionally maintained unread total. Both enables both features. Unmarked sizes use the uncompressed native tree. LZ4 uses framed storage with the same logical page size. MB is decimal. The amplification factor divides bytes submitted to storage by 21 primary payload bytes per record. It includes other indexes, copy-on-write and commit metadata. Device firmware may cause additional traffic. No controller measurements are inferred.

Dirty KiB counts peak staged page payloads, excluding descriptors, fixed cache and allocator overhead. LZ4 uses another 16,992 bytes of measured transform workspace. Lua KiB is the peak tracked Lua allocation through loading. RSS is the high water for the entire process, including Lua and native pages. It is not an additional allocation to add to those columns.

#pagebreak()
= Exact unread totals
An exact registered equality query reads a small vector by key. A writer compares membership before and after each staged edit, updates its private vector and publishes at most one vector per changed collection. The same transaction writes the primary, indexes, counters and revision. There is no second commit or reaction chain.

#include "cost-reads.typ"

Page is the median 12-thread page time with a 64-visit budget. Count and p95 refer to the exact global unread query. Misses are native page-cache misses summed over eleven count calls after the page workload. A warm hit still executes a key lookup. Notify measures dispatch only for one count subscriber after a commit, including delivery. Lua KiB is the absolute peak during the count phase after a full collection, including already resident modules and live objects.

== Cost of changing unread state
#include "cost-updates.typ"

These are 100 single-row commits changing unread from true to false. Both primary indexes stay unchanged. The table includes the existing revision update, commit barriers and any additional pages for the count vector. Small layout shifts can place the count and revision on one page or separate pages. Co-location is never guaranteed.

#pagebreak()
= Reproduction and interpretation
Run `make cost` in the SDK checkout using the same host dependencies as the storage study. The target reconstructs RC1 and the isolated compact-index layer from patches in a private build directory. The count-only and combined cases use the candidate with the same options except for the compact flag. Every variant uses the same native code. No handset files are modified.

The runner starts a fresh process and fresh database per case, repeats each case three times sequentially and checks the newest ID, visible page size, thirteen visits, expected tally, seven badge changes and the final count after reopening. The corpus follows the RC1 assignment of accounts, archive status and tied timestamps. It uses a single peer index plus the compound inbox index. One quarter of threads begin unread. No encryption, direct device or physical power loss is included in these timings. Flush policy stays fixed at 5,002 syncs at 100,000 rows and 52 at 1,000.

The tables take the median of three trial measurements. Each trial includes 100 warm inbox reads, eleven count reads, 100 separate updates and seven dispatches. With eleven samples the within-trial nearest-rank p95 equals the maximum. Use it as a small-sample tail observation. Timing is subject to host scheduling and storage cache state. No overhead has been subtracted. Files `rc1.csv`, `dense.csv`, `badge.csv` and `both.csv` under build/cost contain one row per operation per trial. Load and memory totals repeat across operations. A negative counter means unavailable.

== Reading the results
Count-only saved 269 KiB of peak Lua heap while querying at 100k. Its extra module and state added about 23 KiB during load and 27 KiB while changing unread flags. The serialized counter itself takes four bytes. With both options, the uncompressed loader staged 212 KiB of dirty page payloads versus 248 KiB originally. In the compressed run the combined options saved 1.1% of submitted bytes and 16.5% of file space. An index rebuild purely to reduce LZ4 write traffic has little benefit here.

Uncompressed traffic remains 216 times the primary payload with both options. Even a short key can dirty a full page. The count-only case happened to load faster than RC1, but the baseline had substantial timing variation. Do not attribute a faster loader to maintaining counters. No improvement to sustained hardware write endurance is claimed.

== Deployment choice
Use the count only for a small number of known predicates such as the active account's unread badge. Never make a separate counter for every arbitrary user filter. The vector has a fixed maximum of eight slots. Account changes or edits to the predicate list require a new schema. Store no private strings in schema predicates. Disable the optimization where metadata would expose protected information. The phone wrapper remains outside this feature.

For migration, freeze the source generation, copy into a separate target and compare every declared count against a forced full scan after reopen. Check the visible pages and data before switching. Restore the original routing if a check fails before new writes begin. Existing stores do not opt in automatically. See the RC2 developer guide for syntax, invalidation and recovery.

#pagebreak()
= Acceptance record
The separate correctness walk in `build/cost/large.csv` uses both optimizations with two counter definitions. It checks the global unread total and the unread total among active threads for account 1 after reopening. The four providers below each passed 3,077 page requests over the same 18,462 matches. Each request visited at most thirteen candidates, including lookahead. All IDs and projected values were compared to an independent sort in both directions. A sparse residual filter still tripped the work ceiling.

#table(columns:(1.2fr,2.7fr),
[Environment],[Evidence],
[Tree, mapped, LMDB and SQLite KV],[Full 100k walk and both count scopes. The SQLite provider stores key/value records.],
[All six stock providers],[Boundary integers, embedded zero bytes, mixed string and integer IDs, changed keys, cold reopen on persistent stores, classic and binary count fixtures.],
[Lua 5.4 and 5.5],[Host conformance, sanitized LMDB binding and sanitized LZ4 tree checks.],
[32-bit Lua and NuttX simulator],[Native tree and SQLite ran the new binary layout and counter fixtures.],
[Upgrade and rollback],[A fresh destination resumed a partial copy. Injected counter publication failure preserved the original message, index and count across reopen. RC1 reopened the original source.])

== Fault handling
The randomized fixture compares scoped and global counts with independent record scans after each transaction. It includes insert, update, archive, membership change and delete. A caught application failure rolls back staged changes. Net reversions do not produce badge events. A missing counter vector in a populated disposable store causes a typed failure. These checks complement the existing crash and journal tests. They cannot establish controller power-loss behavior.

== Recheck the candidate
The archive includes the RC2 manifest at `build/sdk/sdk.sha256`, the test log at `build/cost/tests.log` and the portable RC2 rockspec. The RC1 report and its CSV files are historical. Start with `make verify`, `make lua32`, `make seven-check` and `make cost`. The last target writes new tables for the current host. Keep the recorded archive for comparison. Native adapters and the handset wrapper require separate host builds. Do not change a protected phone profile in place.
