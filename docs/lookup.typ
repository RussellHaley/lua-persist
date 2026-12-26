#import "style.typ": *
#show: template.with("Indexed equality reads")
= One Lua query, four execution plans

#note[*Recommendation.* Use the fused lookup automatically. Consider covering the display name for caller identification if dispersed lookups dominate. Keep long notes in the primary record. No prepared-query lifecycle is required.]

All four paths use a fresh Lua query for each operation. They use the same collection API, field validation, transactional updates and index maintenance. The measured changes concern the work inside that interface. The comparison keeps the cost of constructing the Lua query in every sample.
```lua
local hit = contacts:where("phone", number):requireIndex()
local contact = hit:first()
local name = hit:select("name"):first()
```
== Median read latency in microseconds
#include "lookup-p50.typ"

Baseline is the previous seven-path implementation. Fused locates a secondary key and resolves the primary record in one native call. Partial additionally stores the phone and name in the phone index. Full stores all contact fields. Both cover variants use fusion. AES rows add authenticated encryption to the same LZ4 configuration.

The fused path reduced dispersed full-contact latency by 14% and repeated full-contact latency by 28%. Full coverage cut dispersed full-contact latency by 40% from baseline. A name projection with partial coverage saved 28% over fusion alone. On repeated reads, the extra copies in the index provided little benefit.

A complete Lua API can save application code for query building, change tracking and consistency. These timings capture runtime costs. They do not assign a monetary value or time saving to development work. Direct SQL remains a useful lower-level reference in the seven-path study.

#pagebreak()
= Read distribution and memory
== 95th percentile latency in microseconds
#include "lookup-p95.typ"

Each cell is the median of eight per-process measurements. Dispersed hits follow a fixed permutation of contact IDs. Hot hits repeatedly read one contact. Misses use numbers outside the inserted range. This is a steady-state host workload. It does not simulate an incoming call immediately after boot.

== Capacity and peak memory
#include "lookup-memory.typ"

File, process high-water RSS and Lua allocator peak are in KiB. File length is measured after the edits. Dirty counts peak staged pages during the edit phase. The last two columns count native page cache misses over 1,000 dispersed hits, including internal pages. The older binding lacks this counter. A cache miss need not cause a physical flash read. Memory peaks overlap and must not be added.

For the name projection, partial coverage reduced page loads from 2,126 to 1,155. It also raised file size by 20%. A full contact still needs its primary record with this plan. In fact, fetching full rows required more page loads than the fused plan because the partial index is larger. Full coverage raised file size by 52%.

#note[The partial name index had a lower name p95 than the full index in the unencrypted runs. Its median was nearly identical. Duplicating every field is hard to justify for a caller display that only needs a name.]

#pagebreak()
= Cost of maintaining the index
== Median write latency in microseconds
#include "lookup-writes.typ"

Insert 25 is a transaction containing 25 contacts. Each other timing is one separately committed edit. A phone change moves the entry. A rename refreshes both covering configurations. A note edit refreshes the full index only. The compact projection contains a fixed internal revision marker so unrelated edits do not force a rewrite.

== Bytes issued to storage in KiB
#include "lookup-traffic.typ"

Seed includes initialization and 4,000 contacts. Each edit column totals 100 commits. The tree rewrites ancestors, and different page layouts can change the amount of data issued even when the index entry itself stays unchanged. The partial layout wrote more during initial loading than the full layout in this fixture. Smaller index entries do not guarantee lower cumulative writes. No physical wear measurements are implied.

== Workload and limits
The Apple M4 Max ran eight rotations of eight cases in separate processes, for 64 databases. Every store used LZ4, a fresh path and a separate random test key for encrypted trials. Each held the same 4,000 synthetic contacts with permuted integer phone numbers, names, flags and repetitive notes. Every run issued 1,000 queries for each successful read pattern, 500 misses, then 300 edits. The harness reopened and checked every contact through both a full lookup and a name projection and verified old phone entries were absent.

The integer phone key is a benchmark surrogate. Real applications should index a consistently normalized phone string and keep formatting separate. Duplicate numbers return the first matching primary ID in key order. A contact can be edited independently of a returned query result. Existing drafts still require an explicit save.
