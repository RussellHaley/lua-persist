#import "style.typ": *
#show: template.with("LuaPersist API handoff", version: "after 0.3 RC4")

= Start here

Start from the standalone SDK at `~/lua-persist`. Read `AGENTS.md` and the repository development skill at `.agents/skills/luapersist-development/SKILL.md`. Review `git status` before working. This handoff records design decisions and proposals for review. Implementation requires a separate scope and the maintainer's explicit *Engage*.

LuaPersist serves *embedded firmware, single-board computers such as Raspberry Pi, and PCs*. The handset is an embedded consumer with its own NuttX storage service and pinned SDK snapshots. Its software tree is `~/feature-phone/software`. Use these paths relative to that tree.

- `architecture/platform.md` for the handset storage boundary and the U5 AES-GCM handoff.
- `architecture/luapersist-handset.md` for handset integration and `architecture/luapersist-api-register.md` for handset requests to the SDK.
- `architecture/reviews/luna-handoff.md` for the handset build, simulator and qualification workflow.

Handset activation, key custody, device callbacks and board qualification belong to the handset project. The SDK owns data and transaction semantics. The handset simulator uses software Mbed TLS. The U5 hardware option is opt-in and its callback integration and physical-board qualification are pending. The Apple Silicon Mbed TLS acceleration is a separate standalone host build.

= Proposed API changes in order

+ *Explicit creation.* `db:create("people")` is equivalent to `db:create("people", {})`. Require a name, persist the catalog entry and schema immediately, and raise an error if the name already exists. Empty options create a collection with zero records and no secondary indexes. Provider and layout schema requirements still apply.
+ *Lookup only.* `db:collection("people")` checks the durable catalog. A missing collection raises a proposed `PERSIST.UNKNOWN_COLLECTION`. The design has one lookup behavior. There is no dynamic or strict mode flag. Applications can compute a name at runtime and explicitly create that collection. Check existing catalogs and callers when planning the API migration.
+ *Generated IDs with deliberate import.* For collections configured for generated identity, `insert()` assigns the storage ID. A trusted `insertWithId()` path allows imports to preserve an explicit ID and rejects duplicates. Keep `id` as the storage key. Business identifiers can use fields such as `customerNumber` or `externalId`. Reject empty and ID-only rows in the new creation contract. The default generator is open. Sequential integers favor local write locality, while GUIDs support records created independently across devices. Any caller that needs replay deduplication needs a stable explicit ID or a separate uniqueness rule.
+ *Save several existing drafts.* Proposed `persist.saveMany(drafts)` skips clean drafts, checks the changed drafts' revisions, and commits them together if they belong to the same database and fit one transaction. Mark drafts clean after a confirmed commit. A conflict aborts the group. Preserve the existing `persist.save(draft)` and `db:transaction(fn)` patterns. A capitalized `Save` can be a local application helper.
+ *Bulk updates.* Proposed `collection:updateMany(query, fn, opts)` accepts a query on the collection and a Lua function returning a patch or nil to skip. Capture the matching identities and expected revisions before mutations can move rows into or out of the predicate or index order. Bound the work list and report committed progress and conflicts. Back-end-specific write capacity may reduce the effective chunk size. Define the synchronous API separately from durable job recovery.
+ *Native write-budget configuration.* Expose ordinary dirty pages at startup and consider extra headroom for bulk jobs. Standardize provider-reported capacity and commit outcomes before adaptive batching. Keep the logical transaction record budget portable and make it a write setting. Today it is exposed as `notifications.maxChanges`.

The current release tag is `v0.3.0rc4`. None of the above should be described as a released SDK API. The proposed `_id` rename was discussed and the working recommendation is to keep `id`.

#pagebreak()

= Bulk writes and transaction guarantees

Today `insertMany(n, fill)` is the bulk insert API. The callback fills a cleared borrowed row, and each call is atomic. Use repeated bounded calls for a large import or place compatible writes in a single explicit transaction when they fit. There is no current `updateMany` helper. Use a loop over `update()` or `updateIf()` inside each explicit transaction. Collection handles captured in a closure use the active writer on the same database. The callback's `tx` argument is an optional lookup for registered collections.

The default `maxChanges` is 256 changed primary records per transaction. No-op updates consume no change slot. Index and metadata writes can consume dirty pages even though they do not count as separate application records. A transaction that runs out of dirty pages during staging rolls back as a unit. A caught write error still poisons the writer. The engine never silently splits an explicit transaction.

For `updateMany`, treat an optional batch size as a ceiling and let the provider limit how much fits. Retry a smaller chunk only after confirming rollback and identifying a capacity error that smaller chunks can fix. Stop on a revision conflict, a single item that cannot fit, or uncertain publication. Treat an uncertain commit as a recovery case. Reports should identify confirmed progress. Repeated credits and imports need an application idempotency rule, such as a month marker written together with the interest credit.

== Durable Batch

If introduced, `Batch` is *always durable*. Its purpose is to let callers run a large job without writing the chunking loop. Each chunk atomically publishes its record and index updates with a durable progress checkpoint. After 13 confirmed commits, those changes stand. If chunk 14 rolled back, resume from 14. If power or acknowledgement was lost during commit, reopen and inspect the checkpoint. If it includes 14, continue with 15. Earlier chunks can be visible before the job finishes. Whole-job atomic visibility would need a different operation.

The durable job representation and resume API are open. The engine can generate an opaque job identity to locate a checkpoint. If named handlers are used, stable names can identify compatible code through upgrades without a separate version field. A previous proposal to precompute and durably store every patch was rejected. Treat the examples from the design discussion as sketches. Settle how to preserve the target set and resume safely without making the public API unnecessarily complicated. A provider must support durable checkpoints before offering `Batch`.

== Batch memory as a percentage of currently free RAM

The current native engine has 4 KiB logical pages. The optional 384 KiB build caps the read cache at 32 pages and dirty pages at 34. The general native build allows 128 dirty pages. `cachePages` is configurable today. The dirty-page limit is set at build time. The fixed-pool buffers are statically reserved, and the general build allocates dirty buffers on demand. Thirty-four page payloads are 136 KiB before bookkeeping.

The proposed `dirtyPages = 34` reserves an ordinary write budget at open. A batch option such as `minFreeMemoryPercent = 20` describes a *live free-memory floor*. Before each chunk, the host can lend extra buffers if granting them would leave at least 20 percent of the relevant system memory free. The denominator and allocator query belong to the host. A stale free-memory sample is insufficient. The grant must actually reserve or allocate the buffers, within an explicit ceiling. The engine holds the resulting budget fixed for the transaction, clears sensitive buffers as required, and releases borrowed memory after commit or rollback. If it gets no headroom, it continues with the base reservation and smaller chunks where possible. The floor limits what Batch borrows. Other system work can still consume memory afterward.

On bare metal, the linker or board configuration supplies memory bounds and the allocator reports what it can actually grant. On NuttX and general-purpose systems, use the applicable host allocator or system budget. LuaPersist consumes the grant and tracks pages in use. Leave internal versus external RAM placement out of this API design. Apply native page budgets to the native provider only. SQLite has its own page format and cache policy, and LMDB exposes map sizing. Neither shares the native dirty-page control. Keep batching, logical limits, and recovery semantics consistent across providers where supported.

#pagebreak()

= Secondary index schema work is parked

Ordinary inserts, updates and deletes maintain secondary KV entries in the same transaction as their primary records. Only affected index entries change. Covering index values can refresh when their projected fields change. A Lua predicate runs during query execution. Index declarations use stored fields, so an application can compute a derived field in Lua and write it atomically with the fields it depends on.

The existing offline workflow freezes the source and builds a separate candidate with the desired schema. Copying primary rows into the candidate creates all its index entries. After verification the host switches to the candidate and retains the original for rollback. It does not copy the candidate back. The verified maintenance helper is single-collection only. A whole-store replacement for a database with many collections must include every collection. Recopying hundreds of collections for an index change is too costly as a routine workflow.

For future discussion, prefer *offline, index-only maintenance*. If a collection has four indexes and one is changed and one removed, keep the two unchanged indexes in place. Build the replacement in a separate key range while writers are frozen, verify it against primary records, and publish the replacement and catalog change atomically. Reclaim retired entries in bounded steps after publication. Preserve stable identifiers for unchanged indexes, including compound index identities. Before publication, an interrupted build must leave the old schema usable. This is a design direction. Defer both implementation and online rebuild work.

= Verification and evidence

- Start with `make verify` and `make benchmark-quick`. Use the development skill and `platform/qualification.typ` for repeatable suites. When measuring changes, retain raw inputs, runtime and library provenance, memory, and disk usage. Run timed jobs sequentially.
- The core read comparisons are single record, Last 20, and Random 100, including tails. Measure full create, read, update and delete. Report Mbed TLS alongside OpenSSL and keep board, simulator and host evidence distinct.
- Preserve the earlier eight-engine software-Mbed TLS results and the focused Apple Silicon AES-GCM study as separate evidence. The latter reduced the 100,000-row Random 100 P50 from about 812 to 283 microseconds, with OpenSSL at about 274 microseconds and similar peak RSS. The handset's U5 AES peripheral needs its own integration and on-board measurements.
- Read `docs/developer.typ`, `docs/architecture.typ` and `docs/requirements.typ` for implemented contracts. See `docs/offline-maintenance.typ` and `docs/index-maintenance-review.typ` for current rebuilds and the earlier design review. See `docs/paired-host-benchmarks.typ` and `docs/mbedtls-arm-page-fetch.typ` for host evidence.
