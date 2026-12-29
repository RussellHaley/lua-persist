#import "style.typ": *
#show: template.with("Architecture", version: "0.7.0")
= Three Lua mechanisms, one commit boundary

A view asks for the two newest unread messages. A producer writes three records. The view gets one result change on dispatch, regardless of how often the producer edited the records. A separate reaction can maintain a badge without calling the view or recursively invoking another reaction.

#table(columns:(1fr,2.5fr),
  [*Mechanism*],[*Responsibility*],
  [Metatables],[Share record, collection and query behaviour. A record proxy routes user fields into a private draft. A transaction scope resolves collection names only during its transaction.],
  [Closures],[Capture predicates, the current index traversal, visit counters and each consumer’s private receive token. A fresh traversal makes the same query reusable.],
  [Coroutines],[Run transaction and visitor bodies to completion in one resume. Reject suspension while a provider handle is open. A stream has a separate long-lived coroutine that may wait between deliveries.],
)
== Execution path
#block(fill:pale,inset:12pt,width:100%)[
  #align(center)[
    *Collection or tracked edit* → transaction → index updates \
    ↓ \
    Validate change set and reserve reaction capacity \
    ↓ \
    *Provider commit* → advance revision \
    ↓ \
    Mark subscriptions dirty · queue matching reactions \
    ↓ \
    *Dispatch pass* → refresh views · resume streams · run queued jobs \
    ↓ \
    A reaction may start a new, scoped transaction
  ]
]

== Ownership
One Lua runtime owns a database. A collection describes its key space and indexes. An edit owns a detached tree and baseline. A subscription owns its previous query result and optional waiting coroutine. The environment holds strong references to registered subscriptions until closure. No native cursor crosses an observer suspension.

#note[Read-only observation is a cooperative API rule for one database handle. A Lua script with unrestricted native access is a trusted caller. The operating system remains responsible for isolation.]
#pagebreak()
= PQuery relationship reads in 0.8 development

Keep declarative relationship descriptions in the immutable query. Bind them to the owner's collection registry before opening one reader. For each outer row, evaluate predicates in order and stop on rejection. A related ID uses a primary get with optional row checks. For any other key, split a fully constrained index prefix around the varying field. Encode the field with the index codec and check the first key at or after that prefix. Reject plans needing a residual scan. Apply projection and result limits after filtering.

Each predicate caches positive and negative decisions by typed key. All predicates share limits of 64 entries and 2,048 encoded key bytes per execution. On saturation, probe uncached keys directly. These are initial host settings. Lua object overhead and provider buffers require separate measurement.

A bounded page ends without lookahead. Its token points to the last examined outer key and binds the owner, collection, declarative filters including related names and equalities, ordering, projection, paging mode and database revision. Any committed revision change invalidates it. Each request creates a new reader and cache. Ordinary pages retain their previous and next navigation.

== Experimental bitmap counts

An unrestricted, declarative full count can prepare related ID membership maps inside the same reader as the outer traversal. Each map represents a contiguous range of packed integer IDs. A range with holes still represents those missing IDs as absent. All maps share a 4 KiB limit on the payload of their words. The Lua table structure uses additional heap, including any unused array capacity. Profile the whole request with allocation tracking.

Lookups fall back to the existing bounded probe cache when the related collection uses another layout, has string IDs, or spans more integer IDs than the remaining bitmap budget. The prototype keeps the existing paths for short-circuit terminals, ordered queries, projections and explicit visit budgets. It builds maps again at each count so a related commit is visible on the next request.

= From edits to observable results

== Transaction algorithm
+ Resolve the primary key. Reject stale revisions, duplicate inserts and changed IDs. Capture the first before-image per touched key.
+ Stage the replacement and remove obsolete index entries inside the same transaction. Later reads can see staged values. An exception during staging marks the writer failed even if user code catches it.
+ Compare the final encoded data with the original. Restore the old row revision for reversions. Eliminate insert/delete pairs and updates that return to their original values.
+ Abort an empty transaction without advancing revision. For a nonempty change set, order keys, reserve reaction jobs, store the revision, then commit. Publish in memory only after success.

== A moving window
A subscription stores ordered pairs of row ID and encoded projection. During a refresh, the observer scans the latest result and compares stable IDs. This example orders by descending timestamp and then descending primary key.

#table(columns:(1.2fr,1.4fr,2fr),
  [*Operation*],[*Visible IDs*],[*Delivered change*],
  [Subscribe],[100, 99, 98],[Baseline retained],
  [Insert 101],[101, 100, 99],[Add 101 at 1. Remove 98 at 3.],
  [Mark 100 read],[101, 99, 98],[Remove 100 at 2. Add 98 at 3.],
  [Edit 99 body],[101, 99, 98],[Update 99 if its projection changes.],
  [Promote 98],[98, 101, 99],[Report changed relative ranks among retained IDs.],
)

Position numbers are one-based. Removed positions refer to the old view, additions to the new one. Moves are descriptive. Reconcile by ID or reread the current window instead of applying moves sequentially. A retained row can both move and change value.

== What observers can miss
Several commits before dispatch may collapse into one refresh. A row that enters and leaves between refreshes can remain invisible. Paused observers catch up to the latest snapshot when resumed. Use reactions for per-transaction work within a running process. An audit trail requires separate durable storage.

#pagebreak()
= Containing update chains

#note[*Invariant.* A callback cannot recursively publish a new callback. A matching rule creates a queued job with a root revision, source revision, parent and depth. A child waits for a later dispatch pass.]

== Worked example
#table(columns:(1fr,2.2fr,1.15fr),
  [*Pass*],[*Work*],[*Result*],
  [Receive],[Commit a new message.],[Revision 41],
  [First pump],[Observers refresh. Rule A reads messages and writes a summary.],[Revision 42],
  [Second pump],[Rule B reads the summary and writes a badge.],[Revision 43],
  [Third pump],[A badge observer updates the display.],[No write],
)
All jobs inherit root 41. The rule graph has edges from messages to summaries and summaries to badges. A rule from badges back to messages fails registration. A runtime ancestry check separately rejects a repeated rule on a branch.

== Bounds and failure semantics
- The transaction counts distinct changed keys. The chain counts effective writes and scheduled jobs across all branches. A no-op generates no downstream jobs.
- A full pending queue or exhausted budget rejects the candidate transaction before commit. An earlier successful source write remains visible. A failing volatile reaction is disabled. Durable mode halts until recovery.
- A dispatch has a work-item budget. Observer priority rotates. With one slot and both kinds of work waiting, passes alternate between jobs and observers. Newly queued descendants wait for a later pass.
- Stream suspension is legal only through the private receive closure. A failed subscription is closed and recorded. A stream receives a plain event after the snapshot reader closes.
- A chain covers work scheduled by this handle. Writes triggered later by unrelated timers, processes or external services start new chains. Cross-system provenance requires a protocol at that boundary.

== Design limits
Callbacks execute cooperatively. A callback that never returns can occupy the Lua task even with a one-job dispatch limit. Subscription snapshots bound row count, while encoded row size and predicate complexity remain application responsibilities. Default volatile mode rejects close with pending jobs and loses them on process exit. Journal mode preserves outstanding work.
#pagebreak()
= Replaceable ordered storage

The core addresses one ordered key space through a small LMDB-inspired interface. The provider controls transactions, durability, physical layout and traversal. The core controls record semantics, secondary indexes, revision checks, observation and reaction scheduling.

#table(columns:(1.2fr,2fr),
  [*Entry point*],[*Contract for a new backend*],
  [`provider.open(path, opts)`],[Return an environment with exclusive application ownership. Raise an error for failure.],
  [`env:begin(write)`],[Return a stable reader or an atomic writer with read-your-writes. LuaPersist uses one live transaction per handle.],
  [`t:get(k)`],[Return the stored binary string or nil for absence.],
  [`t:put(k,v)` and `t:del(k)`],[Replace a value or remove a key in the active writer. Missing deletes are harmless.],
  [`t:cursor(prefix,rev)`],[Return a pull closure yielding key and value in byte order or reverse order. Empty prefix visits all records. Exhaustion returns nil.],
  [`t:commit()`],[Publish all writes atomically. Report failure by raising. A returned false value is insufficient.],
  [`t:abort()` and `env:close()`],[Abort is idempotent after failure. Release all transaction resources. Close the environment after work drains.],
)
== Key layout and portability
Format marker `LuaPersist/2`. The record prefix uses `r` plus collection and ID. An index uses `x` plus collection, field, value and ID and points to the primary key. Keys `s` and `n` preserve schema and collection name. String components use hex with a terminator. Integers use sign-adjusted fixed-width hex. Keep bytewise collation and respect provider key-length limits. Values encode strings, booleans, signed 32-bit integers, IEEE binary64 floats and plain acyclic trees up to depth 32. The generic codec adds a float tag followed by an eight-byte big-endian payload. The existing integer tag and all ordered key encodings retain their byte representation.

== Provider choices
The memory implementation copies a map for writes and sorts matching keys on traversal. File mode alternates two checksummed whole-map snapshots and chooses the newest valid generation on reopen. Storage flush guarantees depend on the host. The optional LMDB C adapter repositions by key for each step to bound native cursor lifetime. For target flash, implement this contract directly and rerun the provider matrix before considering integration.
#pagebreak()
= Native copy-on-write tree

The experiment borrows ordered cursors, a single writer, immutable committed pages and alternating roots from LMDB. It has an independent file format, a single active transaction, and a small native Lua binding. It cannot open LMDB files.

#table(columns:(1fr,2.5fr),
  [*Region*],[*Purpose*],
  [Pages 0 and 1],[Alternating descriptors hold a magic value, generation, root page number and CRC. The first descriptor represents an empty generation.],
  [Data pages],[4096-byte pages hold sorted, length-prefixed key/value pairs. In a branch each value points to a child whose inclusive lower bound is the key. Leaves contain binary values.],
  [RAM],[An allocation map records 32,768 page states. A 16-page cache holds reads. Up to 128 dirty pages are allocated on demand. An overflow fails the write.],
)
== Write and recovery protocol
+ Copy a modified leaf and the path from its root. Reuse the dirty copies inside this transaction. Split a full page. A growing run near the right edge gets a denser left sibling.
+ Write changed pages and wait for the first sync. Keep every page reachable from either retained root intact.
+ Write the alternate descriptor and sync again. If publication is uncertain, refuse further transactions until reinitialization. After success retire superseded pages for one generation before reuse.
+ On reopen select the newest checksum-valid descriptor and walk the retained trees to rebuild free space. An invalid newest descriptor permits fallback. A damaged reachable data page fails open. CRC detects accidental corruption only.

== Costs and boundaries
The original implementation scanned variable-sized entries and sought again on every step. Read-only tree cursors now retain their traversal path. The allocator and full reopen walk consume time proportional to configured address space or live pages. Empty leaves remain allocated until eligible for a foreground or idle merge. The maximum encoded key is 256 bytes and the maximum value is 1,728 bytes, including journal records and manifests. A single oversized job aborts its source transaction.

This is a bounded research store. The 128 MiB file address ceiling is a simulator limit. The application must own its environment exclusively. The classic tree lacks interprocess locks, concurrent snapshots, overflow pages, encryption and a raw flash driver. The separate framed prototype explores encryption.
#pagebreak()
= Durable reaction recovery

#note[*One local commit* contains the business mutation and its new jobs. A successful reaction commits its own database effects, deletion of its input job, the next jobs and their updated shared budgets together.]

#table(columns:(1fr,2.5fr),
  [*Key*],[*Value*],
  [`J`],[Ordered manifest of names, positive integer versions, source collections and write scopes. Stored on the first effective journalled commit.],
  [`Q + revision + ordinal`],[Pending job in FIFO order. Contains the rule, source revision, causal root, depth, path and affected IDs with operations. Payloads and executable code stay out of the journal.],
  [`C + root`],[Shared counts of scheduled jobs, effective writes and remaining jobs. Remove when the last outstanding job is acknowledged.],
)

== From reboot to execution
Opening a journalled store holds writes and dispatch. Register the same rules in the same order. The owner must check current authority before requesting resume. Compare the manifest byte-for-byte, rebuild the bounded queue, verify chain counts and share each restored budget among siblings. A version mismatch leaves the queue untouched.

A failing handler rolls back its transaction. The failed job goes back to the head and the handle blocks. Reopen after diagnosis. The failure diagnostic and suspension flag are in memory. Automatic retry loops across boots are unsafe. A handler that commits no record changes still consumes its job and advances the revision. The observer list remains transient.

== Side effects and evolving rules
A handler can start again after interruption. Keep it deterministic and confined to local state. An external adapter needs an outbox, a stable operation identity and reconciliation before retry. A registered version identifies semantics by convention. The library cannot tell if the code changes without a version increment. Provision a new ruleset through a migration after reconciling existing jobs. No automatic conversion is implemented.
#pagebreak()
= Read mapping on serial NOR

The intended U5 design has external NOR for several consumers. The first hardware experiment should use a reserved scratch partition with a single storage owner. Keep the OS, critical handlers and storage driver executable while the external device is busy.

#table(columns:(1fr,2.4fr),
  [*Step*],[*Candidate target contract*],
  [Read],[Validate partition and page bounds. Hand out a read-only view for the duration of a lookup. Release it before waiting, yielding or starting a program operation.],
  [Prepare],[Construct changed pages in RAM. Choose pre-erased space. Quiesce readers and other bus users as required by the controller, then switch to the device command path.],
  [Publish],[Program in supported chunks, check completion and verify data. Append a root record only after its pages are complete. Invalidate stale cache lines and restore read mapping.],
  [Reclaim],[Protect both root generations. Use multiple erase units and rotate metadata records across them. Erase only when all referenced pages are obsolete or safely relocated.],
)
== Why file semantics need a separate port
The host mapping uses the operating system to provide coherent read access to a file. The tree copies a page on cache fill. The write path uses file operations and synchronization. Raw serial flash needs explicit command sequencing, erase management and a wear budget. Two alternating filesystem descriptor offsets would concentrate wear if translated literally to two flash sectors.

Evaluate NuttX MTD access and a board-provided read window independently. Require synchronized access, address stability, cache maintenance, a fallback read method and repeatable power interruption tests. Application cursors must never hold a mapped pointer across a coroutine suspension.

== Design references
The platform assumptions are recorded in `software/architecture/platform.md` and the V1 hardware design. ST describes memory-mapped and indirect modes in the #link("https://www.st.com/resource/en/datasheet/stm32u5g9nj.pdf")[STM32U5G9 datasheet]. The storage driver and exact operating modes must be validated on the selected hardware.

#pagebreak()
= Separating records from physical pages
The format marker selects the logical layout. Format 2 retains existing codecs. Format 3 binds collection names to stable numeric slots and stores an exact schema. A collection prepares key and value functions once. Query, change tracking, write validation and journal handling continue through the same provider interface. Format 3 changes application records and secondary references. Internal journal envelopes still use the generic codec. A compact float field is bound by the field list in the durable schema. Its eight-byte big-endian binary64 payload follows the same presence-mask and field ordering rules as the existing field types.

Binary identifiers sort by type and then by value in byte order. The primary prefix is a record marker plus a big-endian slot. Indexes add a one-byte field number after their own marker and slot. The field number follows the sorted list of indexed names. Use the C locale throughout. Schema changes require a verified logical copy so that all secondary entries are rebuilt together. In 0.5, create commits the schema and name binding even for an empty collection. Lookup reads the existing catalog entries and reconstructs the same key and record codecs. The 0.4 storage encoding is unchanged.

== Native publication order
A framed tree edits 4 KiB logical pages under temporary identifiers. At commit, resolve children before parents, trim unused space, try the configured compressor and allocate a contiguous run of physical units (512 bytes for LPS3). An authenticated parent records each child address and fresh 12-byte nonce. The root descriptor binds the root page in the same way. Authenticate each frame independently. Synchronize data before replacing the alternate descriptor, then synchronize that descriptor. Keep both generations reachable until publication succeeds.

Two descriptors precede the data area. Each frame has 32 bytes of header and a 16-byte tag area. The header includes physical location, transform identifiers, lengths and nonce. With encryption enabled, the header is associated data. Validate bounds before reading the tail and verify the tag before any decompression. Unused padding is outside the authenticated contents. CRC checks the reconstructed logical page. The authenticated mode requires both descriptors to verify on reopen.

== Operational boundary
Each database needs an exclusive owner and unique key. A production secure service must bind the database identity and expected generation to protected state, enforce key lifetimes and control access. An authenticated frame alone cannot detect replacement of the entire store with an earlier valid copy. A torn encrypted descriptor can prevent access, so the device design needs a trusted recovery method. The experimental opener also creates stores at empty paths. Production must distinguish first provisioning from unexpected loss.

#pagebreak()
= Native read execution
The provider boundary exposes optional compact and bounded-window functions. Generic providers continue to satisfy the original ordered transaction interface. The native module builds paired closures from the validated schema and uses the identical byte representation. It can return a row without a revision wrapper, or extract a single scalar while checking the remaining lengths, masks and field requirements.

== Lifetime and memory
Each native read cursor retains a transaction generation, direction, prefix and a bounded stack of page numbers and byte offsets. It rejects access after commit, abort, closure or a new transaction. Cache slots may be replaced between calls. Slot pointers live only until the next page access. Writable transactions continue to seek by the previous key to see staged changes.

A sparse directory on each of sixteen cached pages stores at most 64 offsets. The first lookup scans the page and the second builds an offset every sixteen records. Replacing a slot invalidates its directory. The 2,064 bytes of directory state and 3,072 additional CRC table bytes increase each tree owner by 5,136 bytes. These tables leave the persistent checksum unchanged.

== Ordered windows
For a supported query the binding allocates one result array, advances an index cursor, resolves each primary record and invokes the compact decoder. Rows are detached Lua values. Empty results, optional values, false booleans, integer extrema and escaped string IDs follow the ordinary query contract. Function projections, filtered queries and writes use the general evaluator. Missing index targets fail the read.

== Authenticated storage
A separate STM32U5 lab build calls the HAL GCM and RNG interfaces inside the frame layer. The worker must own AES exclusively. The test path resets the peripheral between operations. Only a successful comparison with Mbed TLS allows key loading. The adapter requires board hooks and a functioning tick source. It remains disabled in the host and simulator builds. The trace attributes extra traffic to authenticated branch references. No parent binding was removed.

#pagebreak()
= Indexed equality and index payloads
An unordered declarative equality with a single primary ID can read the complete key through `get`. A plain `first()` uses the collection point reader without constructing a derived query or a one-row array. The bounded evaluator checks the encoded key limit for seek providers and records one visit for an existing key even if a remaining filter rejects it. A miss records zero visits. The original plan still handles policy-controlled reads, private collections, writers, callback predicates or projections, duplicate ID filters, ordering, ranges and pagination. Visitor callbacks retain the non-yielding reader boundary.

The query planner recognizes one equality filter on a declared secondary index, with no explicit ordering and either no projection or a named field. A nonzero first-result request can use the fused native path. It positions a cursor on the encoded scalar prefix, checks the complete prefix and reference suffix, then returns the first matching primary ID in byte order. The existing sparse offset directory narrows the starting position in a cached leaf.

The native path returns a single detached result directly. The previous implementation used a Lua cursor, a separate primary lookup, record conversion and a one-element result list. Active writers use the generic evaluator to retain staged reads. The planner creates no prepared queries or long-lived database handles.

== Optional covering storage
A binary compact collection may bind an index to extra field names. The cover declaration participates in the schema signature. Uncovered indexes preserve the previous value bytes. A covered value starts with a two-byte big-endian length, the primary ID component and a compact projection in declaration order. The projection includes the indexed field. The fixed revision marker identifies a projection with no independent edit history. Real revision checks belong to the primary record.

A covered read can skip fetching the primary record. It therefore relies on atomic index maintenance. An edit affecting a copied field replaces the value even when the key stays constant. Changes outside the copied subset avoid rewriting the entry. Changing an index key removes the old entry. A rollback discards all changes together. Any index entry exceeding the provider limit aborts the transaction.

Full coverage may answer a whole-row request. Partial coverage serves selected fields and otherwise falls back to the primary record. The general evaluator also understands covered values for subscriptions, portable providers and transaction-local queries. The deployed application must still enforce access control. Duplication in a covering index inherits the confidentiality and retention requirements of the primary data.

#pagebreak()
= Lua allocation model
== Transaction ownership
Native providers build one method table per open handle. Each begin issues a fresh transaction object. Methods check identity against the current active transaction. Expired handles cannot become valid again through object pooling. Internal reads from a non-yieldable caller use a protected call. Visitor callbacks, writes and yieldable callers retain the one-resume coroutine guard. Streaming subscriptions retain their separate waiting coroutine.

== Value comparison
A compact collection compares scalar keys and values directly. Numeric subtype and float bits participate in change detection, so signed-zero transitions can change projections and identical float values can coalesce. The first before-image stays available for transaction rollback semantics and coalescing. The provider owns the written bytes. Notification planning stores a final presence bit instead of decoding that record again. Nested generic values keep canonical comparison. Reaction items are materialized only for watched collections. All changes continue to count against budgets.

== Query and observer ownership
Derived queries share the collection and existing predicates. Only changed options and the necessary predicate list are copied. The index key is encoded at predicate construction. Query execution retains no provider cursor between calls.

Snapshots hold parallel arrays of IDs and values. For a full compact row with no user predicate, the value is the stored byte string. On unequal strings compare the payload after the schema version and revision. Coalesced edits returning to the same visible value produce no update. An unchanged value can reuse the previous string. Projected or callback-derived results retain canonical encoding. The window is enumerated at refresh, with incremental reuse of unchanged values and an early return for an unchanged diff.

Eligible subscriptions can share one new snapshot per query object within a single dispatch. Paused subscriptions retain their own prior window. Callbacks receive independent event tables. No cache survives dispatch except through an active subscription's current snapshot. No GC policy is applied by the library itself.

#pagebreak()
= Write staging and capacity
An insert batch shares a cleared application table and a transient row wrapper. The provider takes ownership of encoded bytes before the next fill. The pending map holds the original row and final presence for coalescing. Schema binding lasts through one writer. Only compact binary inserts with a signed integer primary key and zero or one integer index, without covering values, can enter native staging. The existing writer owns both mutations and rolls back partial staging. Updates, reversions and other layouts follow the generic path.

The durable journal keeps its manifest and ordered keys. Legacy map values start with `m`. Compact chain values start with `C1` and hold four big-endian signed 32-bit integers for root, pending, jobs and writes. A `Q1` payload carries root and revision, 16-bit depth, a length-prefixed rule name, one ancestor name per depth including the rule and a 16-bit item count. Strings use unsigned 16-bit byte lengths. Tags 1 through 3 encode insert, update and delete with signed 32-bit IDs. Tags 4 through 6 use string IDs. Decode verifies boundaries, tags, path, metadata and exact end. Dispatch passes a flat item copy so a failing callback cannot rewrite retry state.

The native allocator uses a per-handle unit ceiling. A framed dirty node receives a virtual ID until compression establishes its physical length. Both allocators enforce the cap before issuing a data write. Only the single owner may publish, trim or remap. The reclaim scan runs after both barriers and generation rotation, stops at the highest occupied unit and preserves both slots. A failed truncate or sync is recorded separately because the transaction is already published. The fixed map bounds compaction and growth.

#pagebreak()
= Tree reclamation
A foreground delete checks the edited leaf at one-third page occupancy or below. The right sibling is tried first, then the left. A join requires both payloads to fit in one 4 KiB page. The edited buffer survives, records stay sorted and the left lower bound survives. The right branch entry is removed. A unary root can promote its staged child.

A clean removed sibling enters a 128-entry retirement list. Further foreground joins defer if the list fills. A discarded dirty sibling keeps its slot so virtual IDs stay stable. Classic publication skips discarded buffers. Framed publication follows reachable children and regenerates nonce references bottom-up. Aborting clears pending retirements. Successful rotation marks the old units previous-only until the next publication.

An idle step runs synchronously on the owning worker. Branch offsets identify the next leaf. No borrowed page pointer crosses a step. The physical generation guards cursor reuse. Consecutive eligible right siblings merge even on a store created without foreground merging. The initial dense boundary equals the two slots plus the count of live units. High pages with an earlier free run can be staged through the existing first-fit writer. A second sweep recomputes the boundary after consolidation. A final root rotation can release the previous high-water mark. No full-tree copy or side file is required.

Each invocation can publish at most one generation. A scan is bounded by a leaf budget, the tree height, the allocation map and the dirty-page limit. The owner can yield between invocations. Physical progress never enters the logical change pipeline or produces reactions. A restart discards scan offsets while retaining complete generations. Other provider implementations are unchanged.

#pagebreak()
= Physical storage boundary
The tree delegates exact transfer, capacity, flush, remapping, creation durability and shrink operations to storage adapters. The POSIX adapter owns a file descriptor and optional mapping. The device adapter translates checked offsets into a board-authorized range. It latches removal and transfer failures. Both eMMC and microSD use the same sector callbacks. Media identity, DMA staging, cache flush and controller busy completion belong to the driver. No raw path is chosen by the application.

Classic pages use 4 KiB on 512-byte or 4 KiB sectors. The NOR adapter requires independent 4 KiB erase units and programs only after erase. It provides no wear leveling. Framed block storage requires 512-byte sectors. LPB2 and LPF1 describe the earlier partition and file layouts. Existing LPF1 files retain 256-byte units, including their original shared-sector risk. Moving between formats requires copying logical records. Both older layouts support 32,768 units. The board must qualify ordering and real power failure behavior. No physical controller or production partition is configured by this work.

#pagebreak()
= RC1 ordered execution
The 0.2 execution path remains available for existing schemas. Advanced operators lazily load `persist.ranges`. A query branch carries declarative filters, range, suffix order, projection and optional work ceiling. Binding selects the longest usable equality prefix followed by the requested ordering. An unindexed traversal may use the primary directory when no ordering is required. No hidden sort satisfies a demanded order. Explicit index checks and work ceilings are independent.

The versioned `compoundV1` metadata is present only for compound declarations. The secondary namespace uses byte y, collection tag, encoded index name, prefix-free values and primary ID. Atomic updates compare old and new keys, deleting obsolete entries. Classic values reference the complete primary key and binary values reference the encoded ID. Single-field covering values are unpacked before fetching. RC3 can decode a single-field covering snapshot when every requested field and predicate is present. Partial covers cannot satisfy arbitrary callbacks.

== Provider agreement
The effective transaction offers `seek(key, reverse, strict)` returning a key/value pair or end. Forward returns the least key at or above the bound and reverse the greatest at or below. Strict excludes equality. Order is unsigned bytewise. No cursor escapes the transaction. RC3 requires per-plan authorization and a scoped generation for custom ordered access. This is a trusted assertion about every enabled field. A wrapper with heterogeneous protected indexes must keep it disabled until field-aware authorization and ordering are reviewed.

`db:capabilities()` version 1 reports provider, active layout, available layouts, seek, reverse, compound, legacy projection, page projection, statistics, space and maintenance. Custom wrappers conservatively report the active layout only. Advanced explain exposes index, ordering, equality prefix field names, direction, residual count, range kind, budget, covering eligibility, seek and fallback. Legacy explain describes the legacy terminal plan. Add an explicit budget to inspect the page path. Profiles exclude payloads, keys and predicate values. With `withStats()` a page reports visited candidates, returned rows, primary fetches and encoded primary bytes decoded. Absence means unavailable. Engine cache misses, elapsed time and memory limits remain separate.

== Session and event model
A weak-key registry owns continuation bindings while tokens are reachable. The binding includes collection identity, revision, direction and encoded query shape and scope. Reverse paging seeks strictly outside the prior first row and reverses the returned small array. Live subscriptions only refresh unanchored windows. A dirty bit per subscription coalesces commits. Each refresh recomputes the window, diffs retained IDs and values, and emits detached changes. The diff is incremental. The read is a bounded recomputation when a budget is supplied. Exact counts can still scan. There is no per-event backlog for a paused observer. Reaction queues retain their independent admission and journal rules.

#pagebreak()
= RC2 index layout and counters
The opt-in compact compound namespace starts with byte z, the binary collection tag and a declaration ordinal. Schema metadata binds that ordinal and the compact flag. Each field is a prefix-free component. False uses marker 1, negative integers use 16 plus the ordered four-byte payload, integers 0 to 63 use marker 17 plus their value, and 64 to 4095 use marker 81 plus the high byte followed by the low byte. Larger integers use marker 97 and four payload bytes. Strings retain the binary string encoding and true uses 255. The same transform applies to equality and interval bounds. ID retains the original key encoding for ordering. An empty reference directs the reader to the five-byte integer suffix. String IDs retain their explicit reference.

A `countsV1` schema binds an ordered array of predicates. The vector lives under schema slot zero followed by the collection tag. Slot zero is invalid for binary collections and cannot be a classic string tag. Each component is a big-endian signed 32-bit integer. Creation initializes a zero vector. The row writer loads the vector on first mutation, compares staged before and after membership, and maintains read-your-writes. It skips publication on identical bytes, except for initializing a fresh vector. The provider transaction publishes the revision, journal and vector together. Rollback discards the writer's scratch state. Observers use the existing post-commit count terminal and coalesce as before.

= RC3 service boundary
Custom ordered access is opt-in per selected plan. The provider owns authority generations and makes independent decisions for index maintenance, exact equality, seeks, iteration limits, primary fetches and projection. The ordinary cursor can walk a tokenized equality prefix without comparing the returned address to a plaintext bound. The host must invalidate buffered views and stop dispatch on expiry. Subscription invalidations are checked again before delivery. See the integration report for the failure descriptor, conservative commit boundary and verified staging model.

#pagebreak()
= Optional SQLite passthrough
#note[Proposed companion package `lua-persist-sqlite`. This contract describes future work. RC3 does not ship the module.]

The package supplies `persist.sqlite` and depends on the SQLite provider. Core collections, other providers and the default application build have no dependency on this package. Attachment requires a live SQLite database and explicit host authority. Unsupported providers fail without opening another connection.

The provider retains ownership of the connection and exposes a scoped execution capability to the add-on. The capability serializes work with existing transactions, checks the authority generation at execution and expires on close. Never export a raw pointer. Bind parameters and execute one prepared statement per call. Finalize on every exit. Reject yielding during execution and independent transaction control.

SQLite stores LuaPersist data in a private `kv` table of encoded keys and values. Permit SQL only on host-approved relational objects. Enforce this at SQLite authorization time including indirect access through triggers and views. Deny internal tables, schema changes, attachment, extensions and unsafe pragmas. Provision relational schemas separately through trusted migrations.

SQL writes participate in the provider commit or rollback. They produce no collection revisions, autosaves, index maintenance or observer events. Use collection APIs for managed data. Returned recordsets are detached Lua values. Bound row count and result bytes before materializing large queries. On failure discard partial output and use the service error descriptor without exposing bindings.

#pagebreak()
= Native allocation and cache ownership
The C tree owns a copy of its allocator callbacks. `tree_open_alloc` accepts a per-open allocator. Ordinary opens use the system heap unless the board defines `LP_PLATFORM_ALLOCATOR` and supplies `lp_platform_allocator()`. Context lifetime extends through close. Callbacks must provide aligned memory and must never reenter the owner. Allocation failure returns NULL. The tree clears acquired memory.

#table(columns:(1fr,3fr),
  [Region],[Placement and lifetime],
  [`LP_OWNER`],[Internal. Tree state, lookup metadata and the mandatory 16-page working set.],
  [`LP_DIRTY`],[Internal. Pending transaction pages. Release after abort or publication.],
  [`LP_TRANSFORM`],[Internal. Frames, host key material and LZ4 scratch. Library-private allocations remain under library control.],
  [`LP_CACHE`],[Optional blocks of 16 clean pages. Route to approved memory only. Deny growth by returning NULL.],
)

A hash bucket links slots by index. A clock sweep gives recently reused pages a second chance. Committed reads populate the cache only after frame verification and page checksum validation. Dirty pages stay separate. Both plain and framed writes invalidate the previous physical ID. Sparse offsets belong to the slot and reset on replacement. A borrowed page expires at the next lookup. Cursors keep IDs and offsets.

After every 256 lookups the next lookup can add one block if at least 16 lookups missed. Failure counts once per attempted block and falls back to eviction. After 32 consecutive miss-free windows one block is released. Inactivity alone schedules no work. Under external pressure, lower the ceiling between transactions for immediate release. Additional blocks are wiped before release.

== Trust boundary
An authorized read produces plaintext. Process memory, copied results and any external bus carrying unprotected pages are in scope for a confidentiality review. Keep expansion disabled for sensitive stores until the target memory path is qualified. In the current framed engine, purge clears cached pages and transform workspaces. The host must quiesce reads, close the owner, invalidate application views and enforce key revocation separately. The allocator supplies no hardware isolation or automatic lock handling.

= Native authority and writer planning
The post-RC3 owner accepts an opaque key reference. The host supplies the binding and validation and performs authenticated frame transforms. The SDK gates cached reads, writes, cursor movement, publication and dispatch. A denial latches until close. Service-owned lock handling must invalidate views and close idle owners. Verified offline generation copy precedes host-owned activation and retirement.

The native error boundary carries a closed-set cause independently of publication certainty. Physical limits come from the active tree. Collection preflight measures a concrete row with the registered codecs. Admission queries consume a visit budget on the active writer, so its pending changes remain visible. See `handoff.typ` for the contract and failure matrix.

#pagebreak()
= LPS3 large encrypted volumes
The SDK selects LPS3 for every writable encrypted native open. The provider, Lua record layout and transaction contract remain independent of physical allocation. Earlier encrypted formats are migration sources only. LPS3 supports a 3 GiB maximum, 512-byte sectors and 4096-byte logical pages. It requires authenticated encryption. LZ4 remains optional.

The 32 KiB allocation workspace is a union. The small format keeps its byte table. The large format holds a bounded set of encrypted-map working buffers, three directory images and transaction extent lists. Full-width cache tags and retirement references avoid aliasing high addresses. Cumulative read, byte and sync counters use 64 bits. Large aligned byte sizes are returned as Lua numbers when the integer type is too narrow.

An authenticated directory links the current data root and the latest map slot for each of 192 regions. A pending generation chooses metadata slots outside both published generations. Data, maps and the new directory reach a barrier before marker publication. A second barrier protects publication. The allocator excludes pending extents and both durable generations. Reclamation and trimming occur only after successful publication.

Startup checks bounded metadata and the active root. Point reads, staged edits, secondary traversal and cursor descent check child bindings as pages are used. Opening a volume therefore provides less corruption coverage than a complete verified copy. Be prepared for authentication or storage errors during later reads and allocation. The host remains responsible for key lifetime and anti-rollback state.

With LZ4, leaf cells may use byte differences against the preceding cell before compression. Flag 2 denotes this encoding. Bitmaps and directories use a shorter authenticated payload when compression saves at least one sector. Slot placement is unchanged. Decode checks lengths before expanding and validates the reconstructed page. The original LPS3 reader cannot decode all new pages.

Idle compaction follows the child bindings and tests earlier runs in the union of both allocation maps. Publish through the same two barriers as an application transaction. Readers for encrypted LPF1 and LPB2 use the migration entry point. The C file adapter opens the source read-only. Application writes, compaction and commit are rejected.

See `consolidation.typ` for current performance and `scalability.typ` for the initial large-volume study. The policy layer is described in `access.typ`.

= LPS3 read and write tuning

The native writer can encode one compact pair directly for eligible
bulk inserts with integer IDs and integer fields. Updates reuse the
validated compact field slots. Covered, multi-index and other unsupported
layouts retain general maintenance. A compound read window reuses its
decoder layout and decodes the primary payload directly.

On a wide encrypted tree, after two dirty-page budgets of spill rewrites
within a transaction, the pair writer can stage up to 384 short key edits.
The array, order offsets and scratch record fit in unused space in the
existing allocator union. The writer changes group direction between runs,
preserves ascending order inside a group, and applies repeated edits to
one key in caller order. It drains before index reads, other namespaces,
the end of the operation and publication. Primary scans use a separate
iterator confined to record keys. A failed drain prevents commit. The
writer clears staged data on drain, abort and key revocation.

Only work inside the current transaction moves. No new on-disk format,
extra durable checkpoint or change to callback order is required.

Adjacent-cell delta encoding can now be selected for branches as well as leaves. The compressor must save a complete sector over the previous choice. Byte-lane addition and subtraction use NEON or SSE2-capable compiler vectors, Cortex-M DSP instructions when available, or scalar arithmetic. LP_SCALAR_DELTA forces the scalar test path. The authenticated frame layout, nonce bindings and commit order are unchanged.

When spilling an LPS3 leaf whose first cell has an empty value, the writer tries delta compression first if the page is eligible. Compact secondary indexes often fit in a single sector this way. A one-sector result ends the search. For larger results the writer also tries ordinary LZ4 and keeps it if it saves a sector. The two attempts reuse the frame buffers. This changes the preferred encoding on ties for these spills, without changing the decoder or the dirty-page budget.

The tree clears released sensitive buffers through a volatile function pointer to the platform memory fill routine. The same byte ranges are cleared before reuse or release. The codec test compares encrypted spill and ordinary frame sizes and contents, checks both ends of an unaligned wipe and exercises short overlapping vector loads against a scalar reference.

The map summarizer skips aligned full and empty 32-bit words, preserves runs across word boundaries and walks mixed words in bitmap order. The stored largest free run still spans the whole region. A temporary file cap is applied when allocating. See `tuning.typ` for independent comparisons and `qualification.typ` for the SDK source handoff.

= Native shutdown and ownership
The single storage worker owns the shutdown decision. A service request receives no shutdown method. The owner checks Lua lifecycle state and pending work. The native handle rejects active transactions. The tree tracks successful begin through abort or successful commit, guards dirty and retired pages, checks recovery state and validates key authority before accepting ownership transfer.

`tree_sync_close(Tree **owner)` clears the caller's pointer on acceptance. It calls the file synchronization primitive or the fixed device flush, then runs the common release path. The release path attempts unmap and file close independently and clears the usual cache and transform state. The binding releases partition exclusivity and invalidates the handle before returning. No extra database writes or format changes are required. The SDK never retries a failed descriptor close.

The caller retains responsibility for other descriptors, directory durability, vault consistency, publication and restart reconciliation. A close result cannot resolve an uncertain earlier commit. The handset must serialize activation separately and withhold publication on failure.

== Plaintext lifetime
Encrypted stores clear dirty page allocations on release, wipe cache blocks during purge and clear native transform state during shutdown. A revoked key triggers a purge when the engine detects the invalid reference. This is a cooperative check. An authorized lookup still creates plaintext in working buffers and can copy bytes into immutable Lua strings, application records and views. Closing the owner cannot erase those copies. Garbage collection offers no secure erasure guarantee. A reader of live process memory can observe data even with encrypted storage. No physical RAM isolation or live-memory resistance was tested in the shutdown study.

= Proposed memory isolation for the phone
Keep the database worker on the U5. Restrict cryptographic key use to an isolated service. Give the storage worker only a revocable reference and the smallest necessary buffer access. Reserve internal memory for decrypted pages, dirty pages, scratch, worker stack and sensitive Lua allocations. Keep external PSRAM available for encrypted data and public resources. The native allocator by itself covers only the tree-owned subset.

The N6 has a separate power and trust lifecycle. Give it bounded, purpose-specific inputs. Maintain distinct command and data buffers and reclaim them at job completion. Never map the phone store into the camera worker. A returned result creates a new plaintext lifetime on the receiving side. See `memory-hardening.typ` for the hardware gates, sizing assumptions and experiments.

= Implemented internal SRAM profile
The optional `LP_INTERNAL_RAM32` build routes native allocation through a typed 384 KiB union in `.lp_internal`. The checked range is supplied by the linker. An atomic claim protects single ownership. The owner includes its first cache block. Additional slots hold the second block, frame state, LZ4 workspace, dirty pages and allocation state. All slots are bounded and kept separate from the ordinary heap. The runtime reports 34 dirty pages and a 32-page cache ceiling. Ordinary builds retain their existing capacities. The file encoding is unchanged.

Explicit purge, detected revocation and release now clear working buffers through the common native purge path. Final release wipes the entire reserved region before relinquishing ownership. The pool is one part of the memory budget. The Lua heap, stack, operating system, key provider and other service allocations remain outside it. The opt-in build gives B+ tree branch pages preference during eviction. See `branch-cache.typ` for results, lifecycle tests and hardening priorities.

== Eviction and data lifetime
A newly loaded branch enables preference for a short window, unless the worker recently reused a leaf. A leaf hit cancels preference and suppresses reactivation until 16 cache lookups have elapsed. The signed counter moves one step toward zero on every cache probe. A branch admission outside the suppression window resets it to 16. Purge and explicit cache-limit changes reset it to zero. The counter is per owner.

The bounded build starts its scan at the existing CLOCK hand. An empty slot wins immediately. When the cumulative storage read counter is a multiple of 64, ordinary CLOCK applies. While preference is active, the first two sweeps skip occupied branches and give recently used leaves their second chance. Once the preference budget runs out, ordinary CLOCK guarantees a victim in at most one full sweep plus one visit. The maximum is three times the resident page count plus one. This spends no extra persistent per-page memory. Changing the cache limit to 16 in the same build retains this policy. A general build configured with a 32-page ceiling keeps its original CLOCK behavior.

See `docs/memory-security-review.typ` for measured clearing costs, proposed security profiles and the dedicated Lua state design. The profiles are proposals and have no runtime selector. See `docs/roadmap.typ` for sequencing and portability work.

Logical invalidation disconnects a page from lookup. The old bytes may survive in the unused slot. Reuse replaces the page, while explicit purge clears complete cache blocks and frame workspaces. Policy denial and key invalidation are separate events. A policy check may reject a request before reaching the provider. A revoked key triggers a purge when observed by the engine. A trusted service must schedule cleanup independently of the next client request.

#pagebreak()
= Frozen replacement
`persist.maintenance` uses sequential checked opens and closes to support the
single-owner RAM32 pool. The host supplies distinct stable identities and a
frozen generation. A versioned candidate marker binds both schemas, formats
and revisions. Copy commits data and marker in one transaction. Metadata-only
transactions record audit progress without synthetic row notifications.

The auditor independently encodes ordered components and covering payloads,
compares primary keys and canonical rows, checks each expected index value,
then scans primary and index namespaces and reconciles cardinalities and
predicate counts. Equal counts alone cannot hide missing or swapped entries
because expected values are checked individually. A second pass follows
reopening. Host link validation is required. The SDK returns a candidate
identity and revision for host-owned activation. Physical identity, writer
fencing, storage reservation, encryption and pointer durability remain host
responsibilities. Provider barriers determine crash durability.

== Host encrypted frame implementation selection

The OpenSSL 3 key-file owner resolves its AES-GCM implementation at open and frees the reference at close. Every frame uses a fresh cipher context and the existing authenticated frame protocol. The opaque key-reference callback and the Mbed TLS and STM32 paths have their own implementation lifetimes. The host path requires no file migration. See `page-fetch.typ` for timing and memory evidence.

== 0.4 development
An atomic bulk call joins the active writer. A progressive job owns successive writers and stores each checkpoint alongside its data. Transaction-private change records and streamed reaction segments serve different lifetimes. See #link("transactions04.pdf")[bulk transactions and recovery].

Framed writes use a bounded array of per-slot recency stamps and a finite bonus for repeated edits. Stamps move with remapped virtual slots and are rescaled at wrap. Before an edit that may allocate pages, the writer reserves space for the current depth, possible splits and a new root. Existing physical child links retain their authenticated nonces. The writer stages a leaf first and may stage a branch only after every child is physical. The old root remains authoritative until publication.

Each dirty page caches one known cell boundary in memory. A split copies the right suffix before shifting bytes on the left. Merges invalidate affected hints. Cache misses fill an unlinked slot and publish it after validation. Reads copy the parent nonce before descending and reacquire any borrowed parent before walking siblings. A host must serialize each owner and prevent same-owner reentry from device, key and allocator callbacks.

A compact native update scan keeps one encoded row and up to 16 field offsets private to the writer. Lua receives a fresh table. The scanner validates the complete original record before exposing it. Numbered slots in the schema map identify non-indexed fields. Patches can change several integers, booleans or byte strings and resize one string. Deferring that resize keeps the other offsets valid. If staging needs the general path after the scratch copy has changed, the writer fetches the original again without repeating the callback. The scan guard clears the buffer on completion and error. Each closure checks the active writer generation.

For one uncovered integer index or a compact two-integer key, the scan resolves the current physical index prefix and checks required field types. It saves both key values before resizing a payload. After writing the primary value it borrows that same buffer to delete the old entry and insert its replacement, then restores the primary cursor key. Other key layouts use general staging.

LPS3 allocations and retirements share a bounded array from opposite ends. Detaching an unpublished extent still pending in that array cancels its allocation. An extent protected by either durable generation remains unavailable for reuse. When capacity runs short, pending retirements can be staged in the third map slot before retrying allocation. Final publication combines map changes only when all dirty pages and retirements fit. The two publication barriers remain in place.

The tree remembers a staged leaf ID and cell offset after a forward seek. The next same-width overwrite or strict successor can reuse that position only after checking authorization, slot residency and the exact key. Classic files require the most recent dirty slot. A structural edit, spill, ordinary lookup, cache purge or transaction boundary discards the hint. No pointer to a page crosses the callback.

== 0.7 RAM32 file writes

With explicit spilling on a supported RAM32 LPS3 file, the allocator
reserves 112 sectors of 512 bytes plus bookkeeping inside the existing
pool. An evicted transaction page receives a physical address and passes
through normal framing and encryption. The transaction can read that
frame back from RAM. Replacing the unpublished page discards the old
frame. Pressure flushes the oldest frames to make space.

Commit drains retained frames before the first storage barrier. The
root publication and second barrier are unchanged. Abort clears remaining
frames and leaves the old published root authoritative. Already issued
writes still count. The queue does not enable spilling on fixed media.
The Lua arena, native pool, stacks and other application memory have
separate budgets.
