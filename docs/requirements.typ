#import "style.typ": *
#show: template.with("Requirements", version: "0.8.0")
= What the library guarantees

LuaPersist is a single-owner Lua 5.4+ library for ordered records and live queries. The first consumer is a NuttX handset simulator. The testable boundary includes the Lua core, portable storage, native tree, SQLite and an optional host LMDB adapter. The existing phone application remains outside this experiment.

#note[*Acceptance scenario.* Insert messages in one transaction, render the latest unread messages and update a badge in a later transaction. If the badge calculation fails, the original messages must remain available and the failure must be visible.]

== PQuery 0.8.0 acceptance

Ensure a custom seek outside either logical bound consumes no visit and triggers no primary fetch. Repeat the protected LMDB capacity checks with 1 MiB and 16 MiB maps.

Check that ordered ID projections without predicates can explain and read a three-field compact index. Preserve input index requirements for grouping and distinct values. Compare nested writes and rollback in numeric batches above 256 with omitted and empty options. Check source and stripped packages. A basic point read must leave all nine optional query modules unloaded. Verify that paging, grouping and sets load independently.

Run `spec/sdk/pquery.lua` in both layouts on all six host providers. Require one outer result per qualifying record, correct absence after missing keys, query rejection before unbounded related scans, and continuation through tied and rejected candidates. Verify stale tokens after a related write, cancellation and reader cleanup on failure. Compare first-screen IDs against batched reads in `benchmarks/pquery.lua`. Device memory and latency qualification remain separate.

Run `spec/sdk/pquery-joins.lua`, `spec/sdk/pquery-operations.lua`, `spec/sdk/pquery-writes.lua` and `spec/sdk/pquery-conformance.lua` in both layouts on all six providers and with encrypted, compressed binary PTree. Compare joins, groups, sets and writes with independently computed results. Check missing and repeated keys, left join gaps, three collections, cross products, early stop, shared visit budgets, false values and empty inputs. Verify stable ordering and release of readers after a callback fails.

Run `pquery-group-index.lua` and `pquery-set-index.lua` in the same matrix. Check compact and ordinary key encodings, signed boundaries, true and false filters, duplicates, early termination, callback errors, work budgets and rebuilt index routes. Check eligible reads against Lua reference results with zero primary fetches and zero row bytes decoded. Compare both workloads to prepared SQLite on identical saved snapshots. Report Lua and native peak use separately.

Compare both bulk syntaxes for the same source. Test staged membership changes, reverse compound probes, rollback after duplicate inserts, callback errors and exceeded budgets. Reject self-inserts, destination-dependent probes, protected operations and unsupported progressive jobs before mutation. Verify secondary indexes after reopen. Preserve numeric fill and callback update compatibility.

Exercise branched scalar queries with `requireIndex()`, zero limits, order, projection, aliases and coroutine callers. Check that compact pages return detached records, preserve false values, and avoid message reads for a proven absent related prefix without bypassing explicit visit budgets. Replay scalar construction and execution separately from the combined lookup and measure repeated insert groups using the original commit size.

Run `spec/sdk/pquery-planner.lua` on every host provider. Test lazy loading, partial coverage, index requirements, absence proofs, ID validation, callback ordering, page budgets, typed bitmap membership and committed updates. Compare the same encrypted, compressed snapshots before and after optimization. Check ordered IDs and exact counts against the TSV oracle and prepared SQLite. Measure retained heap separately from request peaks.

Compare the ordered three-collection ID list and streaming visitor with LP 0.7 on the same encrypted fixtures. Check that early exits, budgets, callback predicates and committed changes retain their semantics. Verify the aggregate bitmap payload stays within 4 KiB. Track the complete Lua heap separately from that payload. On the saved 100K high-cardinality store, run cold and warm probes at 512 KiB of Lua allocations for the ordered array, a visitor appending to an initially empty array and a streaming checksum. Check the result count and ordered checksum against the source rows. Confirm the collector stays stopped when disabled and a non-journal open rejects a durable journal before loading its implementation.

Check latest-20 ordered records, scalar projections and indexed first-row latency together. Test positive and negative membership during partial index construction, replay, stale tokens, mixed keys and the separate limits on outer and related work. Check that bulk fill clears the borrowed row, preserves distinct pending keys and rolls back failed fills. Verify benchmark source hashes for each SDK.

For PTree time windows, check exact typed membership, bounds across zero, ties, forward and backward navigation, partial projections, missing fields, rollback and reopen on the six providers. Require zero message primary fetches for covered ID pages. An eligible preview fetches only returned records. Compare insert, delete, flag, account, timestamp and body changes on encrypted copies, with provider writes and memory alongside latency.

== Functional requirements
#table(columns:(0.13fr,0.62fr,0.25fr),
  [*ID*],[*Required outcome*],[*Evidence*],
  [LP01],[A replacement provider implements read and write transactions with ordered prefix traversal. Core modules load without LMDB.],[Host matrix and NuttX],
  [LP02],[A successful transaction commits records, secondary indexes and revision together. Abort, yield and failed writes publish nothing.],[Run and faults],
  [LP03],[Detached drafts detect nested edits and reversions. A stale save fails. A failed save leaves its draft dirty.],[Run and faults],
  [LP04],[Queries compose without reading data. Terminal execution supports equality, functions, projection, indexed order, early exit and bounded result windows.],[Run and model],
  [LP05],[Visible membership uses stable row IDs. Removing a row from a window leaves the underlying record intact. An unchanged result emits no diff.],[Run and model],
  [LP06],[Observer callbacks run after commit and cannot write through the same database API. Streams suspend only at receive. Closing stops delivery.],[Run and faults],
  [LP07],[Reactions declare destinations. Reject dependency cycles and unauthorized writes. Share limits across siblings and descendants.],[Run and faults],
  [LP08],[Reject queue saturation before committing. If a dependent job fails, roll back its writes, record a diagnostic and suspend the rule.],[Run and faults],
  [LP09],[Restart from saved simulator data. If the newest file slot is truncated, fall back to the previous valid slot. Reject two damaged slots.],[Restart and faults],
)
#pagebreak()
= Verification and release boundaries

== Repeatable checks
Run `make verify` for the standalone host and `make qualify` for platform qualification. The developer guide gives dependencies and individual targets. Inputs consist of synthetic records. The test harness creates disposable databases and uses a separate working directory for the simulator.

#table(columns:(1.15fr,2.2fr),
  [*Test*],[*What a passing run establishes*],
  [`spec/run.lua`],[Contract tests for reads, transactions, queries, observation, scoped reactions, limits and restart. Reopen mode uses a new process.],
  [`spec/model.lua`],[A deterministic reference model independently sorts a filtered eight-row window. Compare IDs, ranks and change counts after 200 transactions of five edits.],
  [`spec/faults.lua`],[Inject failures on index writes and commit. Exercise invalid yields, shared job exhaustion, observer rotation, legacy tracking and damaged file images.],
  [`scripts/nuttx.py`],[Boot the existing NuttX simulator with hostfs. Run contracts for memory and file, the model for memory and the fault suite. Boot again to reopen the file.],
  [`scripts/asan.sh`],[Run the host adapter, test runner and Lua 5.4 under AddressSanitizer and UndefinedBehaviorSanitizer. The separately linked upstream LMDB objects use standard compilation.],
)
== Gates before handset adoption
+ *Native store.* Implement the ordered provider contract on the actual device. Validate atomic recovery under power interruption, flash exhaustion, torn writes and repeated restarts. Measure wear, memory, worst-case latency and energy against SQLite using matching durability settings.
+ *Durable work.* Qualify local replay under power loss. Add external idempotency, revocation, reconciliation and a protected failure history. Enable the journal for required work.
+ *Runtime enforcement.* Establish actor identity, authorization, memory limits and execution deadlines outside the trusted Lua API. Decide how to handle untrusted predicates and malicious callbacks.
+ *Data lifecycle.* Design protected storage, backups, schema migration and index rebuilding. Verify rollover behavior before expanding the signed 32-bit representation.

#note[Use synthetic development data. The default build has no encryption. The separate study build tests authenticated encryption without device key custody or physical qualification.]
#pagebreak()
= Storage experiment acceptance

#table(columns:(0.13fr,0.59fr,0.28fr),
  [*ID*],[*Required outcome*],[*Verification*],
  [LP10],[A NuttX build runs the native ordered tree and SQLite through the same Lua provider contract. The existing phone tree remains unchanged.],[`make native-sim`],
  [LP11],[Persist a reaction job in the same commit as its source. Commit local changes, job removal, descendant creation and chain counters together.],[`spec/journal.lua`],
  [LP12],[Require explicit restart with an identical, ordered, versioned rule list. Reject missing journal mode and mismatched definitions.],[Version and restart processes],
  [LP13],[A failed job must leave its source and pending intent available. Stop automatic processing. A no-op handler must acknowledge its job.],[Failure and no-op restart cases],
  [LP14],[Simulate interruption on either side of root publication and damage a root. Recover a consistent generation and prevent duplicate committed effects.],[`scripts/crash.py`],
  [LP15],[Collect p50, p95, maximum latency, store size, bytes issued, sync calls and restart cost on repeatable synthetic workloads. Preserve individual trials.],[`make benchmark-legacy` and `make benchmark-large`],
)
== Limits across recovery
The limits suite restarts between sibling reactions and exhausts the original shared job budget. A separate oversized journal entry must roll back the entire source batch and allow a later smaller transaction. Journal mode must reject the volatile memory provider.

== Physical validation still required

No address range is assigned to LuaPersist. The nominal 16 MiB external NOR is shared with recovery and other system needs. A physical port must enforce partition boundaries, erase alignment, write enable and busy checks, fault handling and cache coherency. Measure endurance, wake time and energy on the selected part.

The mapped experiment uses host virtual memory. Native NuttX runs use explicit file reads. Physical acceptance requires repeatable cut-power tests with previously acknowledged data, multiple erase cycles, corrupted metadata, full capacity and a controlled recovery path.

#note[Keep SQLite available as the comparison baseline. Deployment requires an independently qualified provider and verified migration, including old records and pending work.]

#pagebreak()
= Compact storage and confidentiality
#table(columns:(0.14fr,1fr),
  [*Test*],[*Acceptance criterion*],
  [S1],[Open existing format 2 data unchanged. Select format 3 explicitly. Reject wrong slots, incompatible declarations, unknown compact fields and invalid representations.],
  [S2],[Preserve ordered numeric and binary identifiers, embedded zeros, optional booleans, indexed lookup, subscriptions and restart under both Lua number widths.],
  [S3],[Copy named collections in bounded transactions. Verify each logical record and the destination count. Preserve the original store and reject pending reactions.],
  [S4],[Report logical file length, host allocation, bytes issued, syncs, latency, peak Lua allocation, process RSS, native workspace and Cortex-M33 estimates separately. Verify the complete message corpus on reopen.],
  [S5],[Compress only when an allocation unit is saved. Reject unsupported modes. Verify data across host and simulator cryptographic libraries before considering a device port.],
  [S6],[Authenticated builds must reject wrong keys and damaged authenticated content. Test recovery on either side of descriptor publication and resume durable reactions across process exits.],
)
== Gates for production
Keep the experimental engine outside the phone until hardware tests establish key isolation, randomness across resets, key rotation limits, authenticated recovery, resource ceilings and flash durability. A request for encryption must never silently create a plaintext database. Logical copy requires enough private scratch capacity. Unencrypted staging is forbidden for confidential data.

Host throughput and synthetic process stops cannot establish target energy, worst-case latency, erase endurance or safe recovery after a real power cut. The storage report separates these open measurements from implemented requirements.

#pagebreak()
= Comparative performance checks
#table(columns:(0.15fr,1fr),
 [*Check*],[*Acceptance criterion*],
 [P1],[Use identical input bytes, IDs, transaction groups, read order and expected results across seven paths. Retain raw timing and memory rows for every trial and code revision.],
 [P2],[Keep the format stable across portable and native codecs. Reject truncated fields, unknown names, invalid masks and malformed values. Confirm both directions of database compatibility.],
 [P3],[Support ascending and descending index scans through page boundaries. Test exhausted and expired cursor behavior, mixed ID types and read-your-writes after deletion.],
 [P4],[Compare bounded projections with the generic evaluator, including false values, empty results and the limits 128 and 129. Never skip transaction checks or integrity verification for speed.],
 [P5],[Measure written bytes by frame category outside timed trials. Keep encryption and child authentication active together. Require on-device interoperability and fault checks before any hardware performance claim.],
)
The accompanying seven-path report records host results. Its largest remaining relative read gap is indexed phone lookup. Qualification should also cover random scrolling, cold storage and maximum-depth stack use.

#pagebreak()
= Workload tuner acceptance

#table(columns:(0.5fr,3.5fr),inset:5pt,
  [T1],[Trusted Standard workloads opt into bounded, value-free query and transaction telemetry. Aborted and uncertain transactions contribute no committed row changes.],
  [T2],[Recommend scalar equality and compound equality-plus-order or range indexes from observed plans. Preserve available measurements and report unavailable visit counts.],
  [T3],[Build the recommended indexes offline on a disposable native store. Reopen and verify identical results with fewer visits. Exercise capacity and reset on the portable provider.],
  [T4],[Classify unmeasured candidates as needing replay. Use paired read and write costs to rank candidates within a write budget. Verify the inclusive byte cutoff with measured writes on matching disposable stores.],
  [T5],[Show distinct existing-index plans for unordered declarative equality queries. Verify result parity and compare the original query, the best existing-index variant and an offline compound candidate on matching disposable stores.],
  [T6],[Measure PQuery outer visits and related work separately. Report a missing scalar or compound index on the related collection. Build both on a disposable native store and verify that zero-result bounded pages with continuation are counted and can resume.],
)

= Indexed lookup acceptance
#table(columns:(0.15fr,1fr),
 [*Check*],[*Acceptance criterion*],
 [I1],[Existing compact collections gain fused equality reads with no schema migration. Preserve the ordinary Lua query, error and save contracts. No prepared-query lifecycle is introduced.],
 [I2],[Covering fields are opt-in, validated and schema-bound. The query must use primary data when a projection lacks a requested field. Reject a mismatched declaration on reopen.],
 [I3],[Verify hits, misses, duplicate numbers, mixed IDs, embedded zeros, optional fields, false flags, zero limits, ordered scans and compound predicates.],
 [I3a],[Compare filtered compound scalar windows with the general reader for both index encodings. Check ordering, visited rows, primary fetches, exact budgets, false results, missing fields, invalid rejected rows and callback fallback.],
 [I3b],[Compare compact index-only ID windows with primary reads for both predicate orders. Test integer and binary IDs, scan limits, corrupted references, unsupported plans and the older binding fallback.],
 [I4],[Exercise draft saves, transaction-local visibility, rollback, subscriptions, renames, phone changes, deletes and restart. An edit must not expose stale covering values.],
 [I5],[Compare the previous API, fusion and two covering layouts with and without encryption. Record p50 and p95, host memory, file length, page loads, update latency and issued bytes.],
)
Measure optimization against the same Lua-facing operations. Retain direct SQL as a reference for lower-level execution costs. The cost of a separate application implementation, migration logic, notifications and consistency checks is outside a statement microbenchmark.

#pagebreak()
= Lua memory acceptance
#table(columns:(0.14fr,1fr),
 [*Check*],[*Acceptance criterion*],
 [M1],[Capture the unmodified baseline before implementation. Record allocation counts, growth bytes, size buckets, live and peak bytes, retained bytes, RSS, collector CPU and elapsed pauses.],
 [M2],[Measure the six changes cumulatively and in isolation. Keep the input fixture, timing boundaries, Lua build and provider constant. Verify the durable queue, final receipts and query results.],
 [M3],[Reject operations on expired transaction objects, including after a later begin. A suspended visitor or writer must not hold an active transaction.],
 [M4],[Validate equal numeric values of different Lua types, missing fields, reversion within one transaction, branching queries, independent limits and a stable collection reference.],
 [M5],[Preserve notification semantics across pause, resume, coalesced reversion, projected changes, independent mutable callback events, distinct windows and shared subscriptions.],
 [M6],[Compare incremental and generational policies. Report typical and longest measured pauses. Leave a caller-owned Lua state's collection policy unchanged.],
)
The engineering goals are under 300 KiB peak heap, 300 bytes for an internal empty read, 1,500 bytes for an indexed lookup and 6,000 bytes for a 20-row snapshot. The selected configuration meets the three allocation goals. Peak heap remains above target. No measured profile establishes a guaranteed heap ceiling.

#pagebreak()
= Working set and storage acceptance
- Compare bulk ingestion, staging, reaction encoding and module loading independently and cumulatively on identical data. Record growth, peak, retained heap, collector CPU, operation time and resident memory. Attribute retained allocations in a separate build and reconcile each trial.
- Preserve single-transaction visibility and indexing. A failed fill or caught staging error must publish no partial batch. Ensure borrowed rows cannot affect earlier writes after encoding.
- Recover legacy and compact jobs together, preserve callback isolation, reject malformed compact payloads and maintain rule and chain budgets.
- Allow the native tree to grow on demand to a caller-selected ceiling. Report live, previous-only, reusable and trailing space. Preserve both recovery generations during optional suffix reclamation. Surface maintenance failures independently of transaction success.
- Verify growth, deletion, cap exhaustion, restart and fallback after descriptor damage using disposable stores. Check mapped and framed behavior, 32-bit Lua, sanitizers and NuttX simulation. Device power-cut testing remains a hardware release gate.

#pagebreak()
= Tree reclamation acceptance
- Preserve the wire format, signed ordering, secondary references, rollback and recovery across leaf removal. Keep foreground merging optional. Reclaim previously created sparse leaves without requiring new deletes.
- Support idle scheduling on the exclusive owner with a bounded leaf budget. Return completion explicitly and restart stale traversal after a foreground publication. Preserve logical revisions, pending jobs and observable state.
- Validate clean and staged sibling retirement, deep paths, reinsertion, interrupted writes, previous-root recovery and encrypted publication. Exercise mapped and framed files, host sanitizers, 32-bit Lua and the NuttX simulator.
- Measure each policy independently and together on matched clustered and scattered deletes. Report file and live bytes, native and Lua memory, elapsed time, issued writes and synchronization count. Keep host timing distinct from target performance.

#pagebreak()
= Storage and read acceptance
Preserve existing file layouts and recovery. Check partition bounds, explicit blank provisioning, independent descriptor sectors, removal, failed flush, NOR erase-before-program, reopen and encrypted block operation. Compare full and projected ordered reads with individual gets and streaming through 10,000 rows. Verify portable and accelerated checksum interoperability and distinguish host measurements from board evidence.

#pagebreak()
= RC1 acceptance gates
- Existing format 2 and 3 declarations must round-trip between the local pre-candidate Lua layer and RC1. Schema upgrades require a separate destination. Exercise rollback, interruption, stale edits and restart.
- Verify named projection, ranges, ties, continuation direction and rejection of malformed requests on all six stock providers. Test the actual handset wrapper separately and reject unsupported ordered operations before writing.
- For 100,000 skewed threads, compare all projected rows in both directions against a separate sort. A 12-row inbox page must remain within 64 candidate visits at every depth. Sparse residuals must fail explicitly when the bound cannot be proven.
- Compare every delivered window diff and badge to a reference model through 150 randomized transactions. Include rollback, stalled consumers, coalesced reversions, close, callback faults, queue limits and budget invalidation.
- Keep app migration and physical device qualification separate. Preserve existing maintenance APIs. Defer a collection statistics catalog and automatic badge maintenance until an actual consumer establishes update and recovery costs.

= RC2 verification
Maintain ordering across integer width boundaries, embedded zero bytes, mixed ID types and reverse continuation. Keep prior schemas readable. Verify declared equality counts against independent complete scans across randomized mutations, rollback, coalescing, deletion, close and reopen. Exercise missing state and injected failure during counter publication. Test a resumed upgrade with the original RC1 reader before and after copying. Compare each optimization independently, then together, with fixed batch size and barrier policy. Report heap, native dirty pages, process memory, ingest traffic, badge latency and update cost.

= RC3 handset integration
Use H01 through H08 in the RC3 report as acceptance fixtures. Prove explicit map limits, acknowledged-data recovery and typed publication certainty. Deny unauthorized index construction before mutation. Preserve cursor-only token equality and sanitized work diagnostics. Reject stale authority, retain operator focus only when safe, and verify links, tombstones, counters and indexes across interrupted copies. Compare narrow and covered reads under the same record protection, barriers and inbound transaction semantics.

= Encrypted storage and policy acceptance
- Use one writable encrypted native format across file and partition owners. Require read-only access for earlier encrypted generations. Preserve the original source through interruption, full catalog verification and externally managed activation.
- Keep page placement and idle relocation inside the existing allocation workspace. Preserve both published generations and authenticated child identity. Report disk length, issued bytes, native memory, Lua heap and process RSS independently.
- Authorize intent before resource discovery and actual changes before mutation. Apply equivalent grants to batches, cursors, projections, subscriptions and maintenance. Denied operations must never return buffered values or counts. Revalidate at commit and dispatch, distinguish a confirmed commit from an aborted write and expire request-scoped objects.

= Native C contract and performance acceptance
Validate signed lengths before reading caller buffers. Accept the maximum key and value, reject invalid directions and flags, and verify a continued cursor offset is an actual cell boundary. A continued cursor or delete must never require uninitialized output-only fields. Verify native and scalar byte transforms and allocation summaries against independent references. Keep both durability barriers, compatibility with the preceding consolidated LPS3 reader, and independent comparison builds for latency, issued bytes, file length and memory.

= Checked native shutdown
- An idle writable native owner can request a final flush and checked release. Preserve ordinary close and garbage collection behavior. Advertise support per connection. Exclude request proxies and read-only migration sources.
- Reject live work, volatile reaction backlog, revoked keys and uncertain commits before consuming the handle. A rejected operation must leave cleanup possible.
- Attempt each applicable cleanup step once even after an I/O failure. Report sync, unmap and file close failures independently. Invalidate the owner after any completed attempt and release a borrowed partition for reuse.
- Exercise simultaneous failures, interrupted copies, preservation of the original source and fresh verification. Compare with the previous encrypted LPS3 implementation using matching data, elapsed times, memory and disk measurements. See `scripts/checked.py` and `checked-close.typ`.

= Memory hardening study
- Use the current checked-close encrypted LPS3 build as the reference. Compare cache capacity, bounded native allocation, page purging, wiping transform buffers and Lua allocation cleanup. Keep each variant and all synthetic probes out of the production build.
- Measure observable copies of an artificial marker only within the allocated test pool. Check release, retained Lua results, key revocation, failed admission, transaction rollback and reopen. Record time, peak memory, reserved capacity and file size separately.
- Size both Arm targets and identify the additional hardware and software isolation needed for a product claim. Separate physical verification from simulation. Do not transfer phone database ownership or key custody to the camera processor.

= Internal SRAM configuration
- Enable the bounded profile only by build selection. Reserve 384 KiB for one native encrypted LZ4 owner with 16 or 32 cache pages and 34 dirty pages. Reject incompatible allocation paths, competing owners and out-of-range placement. Preserve the normal provider defaults and the existing encrypted format.
- Clear cache and frame workspaces on explicit purge and detected key revocation. Release the full pool before admitting a new owner. A purge must preserve subsequent authorized operations. Verify failed transactions and committed contents across reopen.
- Compare the original encrypted engine, extended clearing alone, a cache-only control, the pool alone and both changes together. Evaluate read prototypes outside the production path. Keep board access-control validation separate from simulator evidence.

= Branch retention in the bounded build
- Restrict eviction preference to `LP_INTERNAL_RAM32`. Preserve the general policy, format, transaction limits and pool size. Accept unused slots immediately. Bound preference scans and verify progress with 16 and 32 resident pages even if all contain recently accessed branches.
- Verify random, fixed-stride, sequential, skewed and changing working sets. Compare the current 32-page build with the previous 32-page policy and a 256-page encrypted reference. Include phase times, memory, page loads, updates and reopen checks.
- Recheck explicit purge, policy denial, issuer revocation, slot invalidation, retained results and release. Separate observations about the instrumented pool from any claim about board isolation or the rest of process memory.

= Offline maintenance acceptance
Require a frozen, exclusive source and an isolated candidate with distinct
host-attested identities. Preserve the authoritative source on failure.
Checkpoint copy and audit progress durably, bound logical visits and bytes,
and reject oversized rows and unsupported modes. Verify primary identity,
independent index keys and values, counts and application links. Reopen and
repeat validation before returning a verified candidate. Test interrupted
acknowledgements, corrupt entries, stale identities and insufficient capacity.
Require protected scratch and host-enforced space reservation. Keep activation
and retirement host-owned. Defer online repair and incremental replay.


= Security profile admission

== Bulk operations and job ownership
Bulk operations must respect the request interface of each profile. Standard policy requests retain checked inserts.
Keep job management and callback updates out of restricted requests. Private and Sensitive grants retain
their read projections and conditional write limits. Secret requests remain typed provider operations.
After key revocation, stop callbacks and discard the unfinished transaction. A progressive job may retain
only previously committed checkpoints. Check durable rows and job state on reopen. Run the encrypted
Private fixture with both host cryptographic providers. See `docs/security04.typ` and `make security04`.

== Profile selection
An omitted profile or explicit Standard preserves the existing store behavior. Encryption, authorization and cache configuration still apply independently. Report the active profile in owner capabilities. Reject invalid profile values and recognized profiles whose required controls are unavailable before touching storage. See `spec/sdk/security.lua` for the open-time contract.

== Trusted owner retirement
The trusted host must be able to fence new requests and retire a policy-owned engine from its serialized worker on lock or revocation while it is idle. Test this without another client request. Suppress delivery from a request whose owner was retired, preserve commit certainty, and report whether release consumed the owner and whether storage reconciliation is required. Preserve a monotonic reconciliation requirement across ordinary close, checked close, delivery failure, and every retirement retry, including an already-closed owner. Exercise uncertain commits and committed-but-undelivered Private and Sensitive mutations, and verify durable state after reopen. Only trusted code can initiate retirement. The caller owns cleanup of records delivered before retirement.

== Native residual data
An encrypted frame write that leaves a cache slot vacant must clear the detached page. Eviction replaces a full page and block release clears the full block. A failed encrypted frame read must clear the output page and the engine's transform workspaces. A failed encrypted frame write must clear the transform workspaces. Preserve existing I/O and recovery behavior. Verify these paths on synthetic markers and test the encrypted database on reopen.


== Private point-read admission
Require an encrypted native LPS3 owner with an opaque provider key reference, a trusted live-grant guard, and a frozen owner-supplied collection schema and field allowlist. A granted request may resolve only declared collections and permitted point or batch reads through the restricted interface. Filter out undisclosed fields, reject structured selected fields, and forbid unrestricted catalog, query, mutation, subscription and maintenance access. Treat point IDs, found flags and requested revisions as part of the granted read contract. Deny access after retirement or authority loss.


== Private ordered reads and writes
Enable ordered reads only on projected fields with an explicit owner allowlist and index. Bound each read to 128 candidates in one snapshot. Require point and field authorization for every candidate before fetching its row. Fail the whole terminal on any denial. Opt in individually to insert, revision-checked update or revision-checked delete. Snapshot and validate allowed scalar inputs before invoking the policy guard. Preserve existing fields outside an update patch. Retain commit certainty and verify denial, stale revisions, bounds, index order and reopen.

== Sensitive runtime
Require an independent native-created Lua state using the bounded wiping allocator before admitting Sensitive. The host chooses incremental or generational collection and reports the effective mode. Require an encrypted native store, opaque key reference, trusted schema and grant validation. Admit only trusted program code. Bound request and result types, revalidate before delivery, and retire without requiring further client traffic. Verify erasure of the entire arena after state closure, including bootstrap failures and allocation exhaustion. Report storage and arena outcomes separately.

Keep isolated checks and require a single session to reach delivery revocation after two conditional mutations, both with and without an earlier forced allocation failure. Verify the delivery callback ran, suppress its result, preserve reconciliation, reopen the encrypted records and inspect every byte of the retired arena. Run sustained reads and revision-checked writes under both collectors and both host crypto providers with no unexpected allocator rejection. Report the CPU time, tail latency, largest free block and peak occupied bytes for each budget. See `sensitive04.typ`.

== Secret operations
Require an explicitly qualified trusted provider and a declared set of operations. Accept only provider-validated opaque handles with no raw secret input or generic data path. Enforce a boolean or declared fixed-width decimal result and reject invalid output. Fence results when authority changes and retire through the host while idle. Fail closed if cleanup fails and allow retirement retry without admitting requests. Qualify physical custody and platform isolation separately.


== Numeric value compatibility

Classic and binary legacy values must preserve the Lua float subtype. Compact records must support required and optional declared float fields and allow their inclusion in covering projections. Existing integer values, keys and schemas retain their wire representation. A narrower Lua runtime must reject finite values it cannot represent exactly. Verify create, read, update, delete and reopen, and compare the native and portable compact layouts.

== 0.4.0

Run `make rc5-roundtrip` with the RC5 tag available for bidirectional checks on the shared database features. Use `spec/sdk/compat04.lua` to verify the earlier notification limits, nested inserts and handling of missing updates. A staging failure still aborts the enclosing transaction even when caught by the callback.
An interrupted atomic import must expose no partial rows. An interrupted job must recover the last committed prefix and resume without duplicate inserts. The host regression suite exits during each kind of write and checks both after reopening. See #link("transactions04.pdf")[bulk transactions and recovery].

Explicit chunk sizes must survive optimization. Automatic sizing can change only the next chunk on eligible native writers. A new checkpoint must commit with all its mutations and must roll back with them. An interrupted first update after two growing chunks must resume at the next uncommitted primary key. Verify with both encrypted host modules. Notification tracking must preserve changes under repeated updates, including a return to the original value.

An optimized update must preserve primary order, callback isolation, no-op revisions, change budgets, read-your-writes and atomic rollback. The mixed-ID test must interrupt and resume at both numeric and text checkpoints. Verify non-indexed patches, resizing, missing optional fields, index maintenance and a fallback after partial scratch edits. Exercise the writer seek hint through same-size replacements, leaf boundaries, rollback and reopen.


== 0.5.0 catalog

A successful create persists even an empty collection. A failed create publishes no partial catalog entry under an aborted transaction. A lookup loads an existing schema and leaves the revision unchanged. Both classic and binary schemas created by older versions remain readable without a redeclaration. Restricted requests can look up approved existing collections and cannot provision the catalog.


= Offline secondary index maintenance

Require an exclusive trusted maintenance owner, configurable row and byte
budgets, and a durable cursor committed with each batch. Keep the previous
index route until an independent scan verifies candidate keys, values and
cardinality. Commit cutover atomically and reclaim the retired index in
bounded steps. Verify reopen before and after publication, cancellation,
write fencing and post-cutover mutations. Compare direct and sorted
batches on matched encrypted images. Record engine traffic, device model
writes and erases, downtime and RAM independently.

Add, change, drop and rebuild share a maintenance API. The existing
database is the default and the final home of the index. An optional
workspace holds only candidate index entries and keeps a durable job
binding. Commit workspace data before the source checkpoint. Check both
volumes before starting and enforce the native file ceilings on each
step. Pause on definite capacity exhaustion and retain the committed
cursor. Test growth pauses, workspace reopen, callback failures, and
power loss before and after atomic catalog publication on both paths.

== Read-only index verification

List regular index definitions in deterministic name order with detached
results. On supported providers, verify each primary record against its
expected index key and value, then inspect secondary entries for unexpected
keys. Report missing entries, unexpected keys and wrong values separately.
Bound each step by visited entries and encoded bytes. Bind continuation to
the database generation, provider, revision, schema, target and active route.
Require exclusive host ownership throughout and reject stale checkpoints.
Keep checkpoints caller-owned and trusted. Use read-only verification and
offline rebuild for repair. Test corruption, stale continuation, reopen,
budget exhaustion and equivalent results across supported providers.

== 0.7 embedded and integrity checks

- Keep atomic writes and explicit job boundaries. Only adjust subsequent
  automatic requests. Preserve callback and checkpoint behavior on failure.
- Keep both durability barriers. Bound dirty pages and buffered storage
  within the existing 384 KiB native pool. Check abort, access revocation,
  failed I/O, encrypted reopen, publication interruption and ARM placement.
- Check returned values, ordering, duplicate IDs, misses, query budgets,
  field projections and policy checks across optimized and portable paths.
  Verify that eligible exact ID queries use a single provider get without
  opening a cursor. Check both filter orders, empty results, failed reads,
  visitor isolation and zero limits. Keep protected plan authorization intact.
  An update touching an index key or a covered field must maintain the index.
- Check filtered bulk writes in both predicate orders, including misses,
  rejected rows, exclusive bounds, callback predicates and interrupted jobs.
  Verify integer key encodings after offline index replacement and rollback.
  Check encrypted spill traffic, both publication boundaries and the RAM32 pool.
- For compact integer pairs, keep temporary keys within the existing native
  allocation. Preserve equal-key order, writer visibility and the active
  index route. Clear keys on rollback, failed flush and revocation. Compare
  clustered and scattered groups under both constrained and larger budgets.
- Block application writes during preflight. Require a matching journal
  and an empty queue before resuming offline maintenance. A completed
  operation remains committed if its progress callback fails.
- Test isolated delivery profiles and an independent native build without
  SQLite linkage. Maintain host coverage for SQLite and LMDB.

== Insert tracking
Verify that ordinary inserts coalesce independently across collections,
including an identical ID in two collections. Test cancellation, restoration
of a deleted row, a caught duplicate that aborts the writer, and watched
changes across promotion to the spill store. Preserve the revision on a
net-zero transaction and verify persisted data after reopening.
