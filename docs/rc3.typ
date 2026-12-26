#import "style.typ": *
#show: template.with("Handset integration", version: "0.3 RC3")
= H01 · Bounded LMDB capacity
Set `mapBytes` on open to an integer multiple of 4,096 from 65,536 through the host's representable address limit. Choose realistic platform limits. Omit the option to retain LMDB defaults (one MiB on a fresh pinned host build) and its normal reopen behavior. The ceiling reserves virtual address space. It does not allocate that many disk bytes. Reapply the same explicit limit on every open.

`db:capacity()` exposes mapBytes, pageBytes, highWaterBytes and tailBytes outside a transaction on LMDB. The tail excludes recyclable pages and does not predict free disk or a transaction's success. Unsupported wrappers report no such capability. A requested ceiling below the existing file or inconsistent with the effective map fails. Never open two handles to the same file in a process. Coordinate all users, close handles and reopen the same path after an approved increase. Do not retry a partial workflow until its acknowledged steps have been checked.

With the actual simulator service Lua and encrypted test vault, three one-MiB runs accepted 115, 115 and 115 added pairs. Reopening retained acknowledged contacts, conversations and Flow counts, including a possible separate contact commit. Raising the ceiling to 16 MiB completed every run. Three fresh 16 MiB runs added all 998 pairs to the two fixtures. This is a workload example, not a production sizing rule.

= H02 · Service failure boundary
Use `local ok, result = persist.tryOpen(path, options)` and `db:attempt(function() return operation() end)` for one trusted operation. The second result is the first successful value or an allowlisted failure descriptor. Existing calls still raise. The service must not display a caught exception, raw key, path or native string. A descriptor has category, phase, certainty, reconcile and optional stats. Categories include capacity, busy, io, conflict, plan, budget, denied, stale, unknown and other.

A rejected operation before a writer has certainty none. Staging errors have aborted certainty. A provider exception during commit is conservatively unknown even if it resembles a capacity fault. After a successful commit a delivery failure is committed. For either publication case discard the handle, reopen and reconcile the authoritative receipt or outbox before deciding what remains. Do not replay external effects on a timeout. Do not catch and suppress errors inside the attempt callback.

= H03 · Per-plan authorization
A custom environment may implement `authority()` returning a nonempty generation string and `authorize(request)` returning exactly true to permit an operation. Revoke by rotating the generation and closing subscriptions and the handle. This trusted service boundary assumes a single owner and no yield or permission change during an atomic operation. Never give an app the provider, collection object or a Lua callback in the service VM.

Decisions receive collection, encoded schema, index, fields, operation, projection, filter field names, range field, direction, budget and scope. Default deny. Audit the complete schema against an approved declaration. Grant declare, write and writeIndex before constructing keys. Distinguish point, equality, scan, order, seek, fetch, project and iterate. In particular reject callbacks and full-record projections when only named metadata is allowed. A support flag describes the physical interface. Authorization runs at execution. A legacy custom provider retains its cursor contract. A global orderedSeek flag alone no longer enables arbitrary seek.

The test-only encrypted provider permits a reviewed sequence, refuses names, peers and a changed compound definition, enforces projection and budget, then rotates the authority. It is separate from the production handset provider. The SDK cannot decide which fields the handset may disclose.

= H04 · Protected cursor path
The unchanged handset adapter supports a prefix cursor over equality tokens and a primary scan. For example, `c:where("name",name):select({"id","active"}):requireIndex():requireBounded(12):take(12):withStats():toTable()` returns rows and a separate statistics table. Only the trusted service may choose safe projected fields. The adapter does not provide field authorization. Token equality is never treated as plaintext ordering.

The limit checks before a probe. A miss consumes no candidate. At the ceiling the executor cannot issue another probe, even to prove end of data. An exact 60-row count therefore needs at least 61 budget units, while take(12) may finish at 12. Explicit ordered bounds, continuation and paging without seek fail. A budget error returns no page or array. A streaming visitor may already have processed earlier results.

= H05 · Interpreting measurements
Opt in with `withStats()`. Pages carry stats. Cursor toTable returns rows, stats. Visited includes successful lookahead and rejected candidates. PrimaryFetches counts separate record reads. DecodedBytes counts encoded payload bytes sent to the decoder. PhysicalBytes is unavailable (false). A protected attempt that exhausts a budget returns the counters and no result. A separate `getMany(ids,{stats=true})` returns rows, stats with lookups, found and decodedBytes. Repeated IDs and misses cost lookups. Do not add relationship fetches to the candidate limit. For instrumented subscriptions `sub:statistics()` separates the initial snapshot and latest successful refresh. Unavailable snapshots report false. Dispatch timing includes observer delivery. The example measures subscribe separately.

= H06 · Keep operator focus
See `spec/rc3/focus.lua`. Treat an unrelated commit as a possible refresh, never as authorization to replay an old token. Keep the visible ID in the trusted session. On stale continuation, verify operator, profile, account and grant generation again. Issue a fresh bounded first page. Restore focus by ID if still present. Otherwise show a list-changed prompt with the new first page and require a fresh selection. Never jump to a different row and run the previous action. Clear all state on authority or schema change. A distant page gets the controlled refresh. No automatic replay from page one to an arbitrary depth. The measured first-page recovery does not justify implicit dependency tracking.

= H07 · Verified generation copy
The maintenance entry point is `require("persist.generation")(source, target, names, generation, batch, links)`. Use a fixed ordered manifest of all related collections, both declarations open, a frozen exclusive source, an immutable generation ID and a new isolated destination. Use one to 100 rows within the target change cap. Only stock seekable providers qualify. In particular the existing protected phone adapter cannot yet participate. Never downgrade protection to run this helper.

Each committed batch atomically records the collection number, primary position, source identity and revision, schema bindings, destination revision and progress. On interruption reopen both stores with the same declarations and generation. A false first result means more work. The terminal pass compares every record, including tombstones, checks references and covering bytes for each index, rejects excess entries, recomputes counters, and requires the trusted read-only links callback to return true for each row. It receives the collection name, row and target collections. This full pass is offline. Repeat after reopen. Unchanged generation IDs must never be reused for different inputs.

Only the phone coordinator may activate the fully verified profile. It must also verify all outbox and journal invariants, retain the old generation and reconcile before rollback after writes. No journal transfer or automatic routing switch is attempted.

== Acceptance record
The disposable phone build passed 27 of 27 tests in normal mode and 27 of 27 under AddressSanitizer and UndefinedBehaviorSanitizer, with leak detection disabled. These regressions use the existing phone bundle and its original call sites. The new RC3 features run in separate SDK fixtures. Host verification also covered legacy compatibility, simulated storage failures, 32-bit Lua arithmetic, NuttX simulator, protected records, journal recovery, media callbacks and historical replay. No production phone pin, authorization policy, vault, profile, error mapper or device firmware changed.

#pagebreak()
= Independent integration fixtures
#include "rc3-isolated.typ"

Each row summarizes three fresh host processes. Times for H01 are the contact/message loop up to the ceiling or completion. Different completed work makes those timings incomparable as performance ratios. Memory includes recovery and verification. The fixture calls the real handset service Lua, protected provider and simulator record protection with a disposable test vault. An isolated adapter sets the limit without changing the phone. Reopen verification checks all acknowledged synthetic names, phone numbers, receipt IDs, thread links, message bodies and Flow links.

H02 times one complete fault suite with isolated databases. It exercises a rejected open, busy and conflict errors, plan rejection, an index-write fault, actual exhaustion, commit errors on either side of publication, and failure delivering a committed change. H03 and H04 each time 100 warmed 12-row queries. H03 uses a test policy. H04 uses the original encrypted cursor. H05 uses 50 subscriptions and 50 dispatches with a separate four-ID relationship check. A failed 16-visit sparse query retains statistics. H06 uses 50 unrelated commits, timing detection plus a bounded refresh. H07 times 300 records across three collections and three interruptions, including final verification. Reordered manifests, changed generations, invalid links and missing index entries fail verification. H02, H05, H06 and H07 exercise SDK semantics on unwrapped LMDB.

Lua is peak tracked heap. LMDB is the high water of instrumented malloc-family allocations in the pinned host objects. It excludes mapped pages, crypto allocations, stack and kernel buffers. RSS is peak process memory including mappings. These overlapping measures cannot be added. The host LMDB allocation floor is substantial for a handset. No MCU fit is inferred.

#pagebreak()
= H08 · Protected inbox costs
The smaller profile has 1,000 contacts and threads, 10,000 messages, 10,000 receipts, 10,000 Flow references and 1,000 jobs. The larger has 10,000 contacts and threads, 100,000 messages and 100,000 each of receipts, Flow references and jobs. Both use a 256 MiB host map, binary layout, fresh test-vault keys, the simulator's authenticated record transforms, default LMDB durability and a test-only numeric sequence policy. No private names or body text are secondary keys. The phone's shipping wrapper does not grant these operations.

The narrow index stores primary references. The covering variant adds unread and blocked fields to its protected values. Each timed arrival commits the receipt, message, thread activity and unread delta, application badge and Flow link together. Both variants update the same application rows. The policy does not grant SDK schema counters. The last 100 arrivals are separate transactions with one immediately dispatched subscriber. Initial history loads in 20-arrival transactions. The full service fixture in H01 has different economics.

== Latency in µs
#block(width:100%)[
#set text(size:8pt)
#include "rc3-latency.typ"
]

Cells give the median of trial medians, median of p95s and worst observed sample. Each operation uses 100 samples in each of three fresh profiles. Callback measures commit return to observer entry including refresh under immediate dispatch. Dispatch measures the full call. No UI or production worker backlog is included. First, middle and last use bounded numeric intervals and independent expected IDs. Sparse hits the 64-candidate ceiling. Blocked skips every seventeenth thread. Redacted returns only ID and activity. A missing projected field in the cover requires a primary fetch.

#pagebreak()
= Write amplification and memory
#include "rc3-writes.typ"

Bytes per arrival counts successful LMDB page and metadata write calls in the timed section. The meter intercepts pwrite, pwritev and writev in private host objects. Growth is the file length change over 100 arrivals. Controller wear and rewrite volume below the filesystem are unknown. Copy times rebuild a second isolated encrypted store from known dense IDs in 40-row batches and exclude reopen checks. Stage is the additional file. This benchmark copy is separate from H07 resumable verification. Never use its dense-ID assumption for a phone migration.

#include "rc3-memory.typ"

Lua KiB is the tracked VM high water across measured phases, including copy. Write KiB is the Lua peak in the arrival phase. Scratch is the excess of peak tracked LMDB allocations over ending live allocations in that phase. The native high water includes two open environments during copy. RSS includes their mappings. See the raw PEAK lines for each query.

== Recommendation
Adopt both RC2 optimizations for new inbox schemas where permitted. Use compact compound entries for space and transactionally maintained counts for the small, fixed set of badges. Approve the disclosure of each key and predicate first. Do not rewrite protected profiles until reviewed authorization and a verified migration path exist.

Start with narrow indexes. On the large encrypted profile the cover saved about 10 µs per first page and cost about 30 µs per inbound transaction. Its slightly lower write byte count reflects this placement and workload. A covering index deserves a separate decision based on read frequency, update rate, privacy and staging space.

== Reproduce
Use `make rc3` with the matching simulator checkout, pinned LMDB, macOS, Lua, OpenSSL 3, Python and Typst. Use `make rc3-phone` for the isolated simulator suites. The handset source is read-only. The SDK archive contains per-fixture TSVs in build/rc3. TIME lines are operation, sample count, total, median, p95 and maximum nanoseconds. MEM lines contain RSS and Lua bytes, followed by two unused runner fields. NATIVE records bytes sent, live allocation and peak since reset. For H08 use WRITE and PEAK for phase metrics and PASS for copy nanoseconds, original and staged file bytes and copy-phase native peak. Results are host evidence only.

