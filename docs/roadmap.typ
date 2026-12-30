#import "style.typ": *
#show: template.with("SDK roadmap", version:"0.7.0")
= LuaPersist development priorities
#note[*Current baseline.* The working SDK includes explicit catalog creation, lookup-only collection access, observable queries, durable reactions, bulk operations, an offline collection rebuild, checked native shutdown and the optional 32-page LPS3 pool. The milestones below describe proposed work. The handset controls its own pinned releases.]

See #link("transactions04.pdf")[bulk transactions and recovery] for the 0.4.0 API. See `release-0.5.0.typ` for the strict catalog migration. For historical API discussion and the earlier index design, see the #link("api-handoff.pdf")[LuaPersist API handoff] (`docs/api-handoff.typ`).

See #link("release-0.7.0.pdf")[the 0.7.0 release notes] for the new read paths, RAM32 spill buffering and maintenance options. Remaining work includes reducing allocation-map writes on repeated rekeys and testing controller-level wear and power cuts on the intended device.

== 1. Read performance and memory
Measure random p95 alongside median reads, cache misses and elapsed time for the whole sequence. Separate index traversal, decryption, decompression, Lua materialization and result validation. Compare latest-20 windows, projections, indexed lookups and bulk reads at several sizes. Report retained memory and collection costs. Keep provider semantics and authorization checks intact.

== 2. Index management
LuaPersist supports resumable offline add, change, drop and rebuild for secondary indexes, with an optional workspace. See #link("index-rebuild.pdf")[Offline index maintenance]. Frozen-source generation replacement supports primary schema changes and relocation. The host owns exclusive access, activation and retirement. Online index changes need a write-coordination contract.

Regular index definitions can be listed on all six stock providers.
Read-only checks on tree, mapped, SQLite and LMDB support bounded
continuation under exclusive host ownership. Use offline rebuild to repair
discrepancies.

The optional Lua workload tuner captures bounded query and transaction summaries
and finds secondary-index candidates. The query advisor can compare existing index
choices before evaluating a new index. A matched replay can rank candidates
by projected read savings within a write budget. See
#link("developer.pdf")[the developer guide].

== 3. Memory hardening
Trusted idle retirement, wiping of detached encrypted cache slots, and clearing of buffers on framed I/O failure are implemented. Next audit remaining native stack temporaries, and retire outstanding results and autosave buffers at their owners. Sensitive now has an opt-in bounded native runtime and two selectable collectors. See `docs/sensitive04.typ` for the 0.4 allocator and host budget sweep. Qualify RAM placement, worst-case operations and latency on the intended board before handset adoption. Compare with provider-only operations for secrets. See `docs/memory-security-review.typ`.

== 4. Security configuration
The open API accepts Standard as an explicit selection of existing behavior. Private supports projected point, batch and bounded ordered reads, plus explicitly authorized conditional mutations on an encrypted LPS3 owner with a live-grant guard and trusted schema. Sensitive requires the independent arena-backed native host session. Secret requires an allowlisted opaque-operation provider.

The trusted policy owner can now retire independently of client traffic. The desktop and NuttX handset simulators route lock and revocation to serialized storage retirement. See `handset-retirement.typ` for the wrapper and test evidence. Preserve reconciliation across close and every retirement retry. Qualify Private mode with a host that enforces delivery and retires data already delivered to callers before enrolling handset profiles. Extend to subscriptions and other query shapes only after defining and testing their narrower interfaces. Implement policy cache limits and effective capacity reporting for the trusted owner. Use `security-benchmark.typ` and `make benchmark-security` for the separate Standard/Private/inert-Secret contract, and `make sensitive-profile` for the current Sensitive runtime. Qualify Sensitive and Secret on the handset before selecting them for a production profile. Include verified arena placement, provider custody and revocation wiring in the evidence. Keep platform authorization in the host service.

The simulator has paired Mbed TLS and WolfCrypt software baselines. For board acceleration, bring up the U5G9 AES-GCM laboratory path behind the frame provider, then qualify the corresponding N657 CRYP or SAES implementation on the intended N6 board. Benchmark at actual frame sizes after interoperability, timeout, key custody and recovery checks. See `wolfcrypt.typ` for the measured comparisons and hardware status.

== 5. Hardware and cache qualification
Verify U5 and N6 placement, DMA, reset, debug access and storage barriers on real boards. Evaluate an authenticated encrypted secondary cache in external memory. Require evidence for freshness, power loss and failure handling before deployment.
== Low priority · deferred online index management
Online creation, removal and repair remain deferred. Incremental catch-up requires a stable snapshot, atomic transaction deltas including deletes and old keys, bounded replay and a verified watermark. Online repair also needs a transactional catalog epoch, reader retirement and stale cursor handling. Do not enable these capabilities without the protocol and failure tests in the Astra review.

#pagebreak()
= Handset priorities for PTree

Keep the encrypted RAM32 build within its existing 384 KiB native
reservation and account separately for the Lua heap, stacks and result
buffers. Prioritize foreground latency and fewer bytes programmed or
blocks erased. Keep desktop diagnostics and recovery tools optional.

== 1. Schedule work in chunks and measure flash cost

- *Handset service.* Let an authorized import or other progressive
  operation commit one bounded chunk, return control to the serialized
  storage worker and service a waiting foreground read before resuming.
  Keep the request queue bounded and recheck authority on admission and
  delivery. Reads see the committed prefix. Keep all-or-nothing
  operations in a single transaction.
- *LuaPersist.* Own progressive job semantics and durable checkpoints.
  Evaluate a one-chunk step for eligible jobs where the current bulk call
  runs through completion. Keep the handset's scheduling and security
  policy in the service. Reuse job state where appropriate and avoid a
  second durable queue for the same operation.
- *Handset driver and PTree.* Count program operations, programmed bytes
  and erases in the driver when instrumentation is enabled. Keep those
  counters in RAM. Report them alongside the engine's existing bytes
  issued, metadata writes and syncs. Measure foreground wait and job
  throughput across chunk sizes so better responsiveness does not come
  at the cost of excessive commits or flash traffic.

== 2. Add bounded maintenance with the existing owner

- *PTree.* Add an on-demand, read-only physical integrity check in
  bounded steps. Reuse the page validation path and report bad frames,
  malformed tree links and allocation-map inconsistencies within the
  scope checked. Bind continuation to the inspected generation and
  invalidate it on publication. Use fixed scratch space and issue zero
  storage writes for inspection.
- *PTree.* Report the durable generation validated at open and the stage
  of a failed open or uncertain publication to the trusted owner.
  Preserve the current fail-closed and recovery rules. Keep keys and
  record contents out of diagnostics. *LuaPersist* still reconciles
  commit outcomes and resumes jobs or reactions.
- *PTree and LuaPersist.* Extend the existing `compactStep` path with
  read-only preflight and an explicit write budget. Estimate reclaimable
  space and temporary headroom before relocating pages. Track actual
  bytes and syncs during the step. Let the handset defer maintenance
  when benefits are small, free space is tight or interactive work is
  pending. Keep index checks, index rebuilds and schema repair in
  LuaPersist.

#pagebreak()
== 3. Improve reads without enlarging the cache

- *PTree.* Test a cache hint for one-pass scans so inspection or export
  can use existing slots with limited eviction of foreground pages.
  Compare foreground read latency before and after the background scan.
- *PTree and LuaPersist.* Evaluate bounded key-only traversal for counts
  and existence checks. PTree supplies an ordered key traversal.
  PQuery selects it only where keys satisfy the query and existing
  authorization and error behavior are preserved. Keep this path free
  of additional stored counts and index writes.

== 4. Add snapshot readers only for measured contention

- *PTree.* Prototype a small fixed number of read snapshots sharing one
  owner and the existing cache. Keep read and write operations on the
  serialized worker for the first version. Allow a reader of the
  committed generation to finish while a write advances within the
  existing two-generation recovery window. Before the writer would
  discard a pinned generation, wait or expire the reader under an
  explicit lease. An expired reader must restart.
- *Handset service and LuaPersist.* Start with chunk scheduling. Pursue
  snapshots if interactive reads still need to finish during a single
  atomic write. Keep grants and delivery checks in the service. Define
  snapshot visibility and cursor lifetime at the SDK boundary. Measure
  retained flash space, writer stalls, native and Lua memory, and
  revocation across publication. Defer unrestricted reader lifetimes
  and multi-process access.

== 5. Keep exceptional recovery offline

- *PTree.* Explore a host-only export from an independently validated,
  authorized retained generation into a separate store. Require an
  explicit recovery decision. Preserve the source and report which
  generation was recovered. A valid older generation can omit recent
  commits.
- *LuaPersist and the handset service.* Reuse logical verification and
  index rebuild after export. Keep activation, profile identity and
  freshness decisions with the trusted host. Preserve the existing
  job and reaction reconciliation rules.

== Acceptance

Compare with the current handset profile. Track linked Cortex-M33 code,
native high-water memory, peak Lua allocation and maximum stack. Check
single-operation latency, foreground wait during imports, flash bytes
programmed, erase counts, syncs and free space. Exercise lock, revocation,
interrupted writes and reopen. Qualify physical flash behavior on the
intended hardware.

#pagebreak()
= Portability and release checks
== Independent repository and build
The repository contains the C tree, device interface, Lua bindings, providers, tests and Typst sources. The macOS host and NuttX simulator have exercised the native path. The tree uses POSIX facilities and a device abstraction. The combined module includes SQLite. The historical platform script `scripts/native.sh` consumes the handset's SQLite sources, configuration and VFS. The Makefile defaults to a Python environment under the handset tree for some studies.

The standalone host path now builds with `make host` and installed Lua and SQLite. Run `make verify` and see `platform/qualification.typ` for coverage. The matched benchmark contract and current results live under `benchmarks/`.

+ Separate optional SQLite support from the native build. Keep phone-specific configuration in a platform integration target.
+ Offer an optional standalone PTree C package using the existing engine and
  C interface. Record supported builds and recovery semantics.
+ Verify LuaRocks packaging for Lua modules and optional C modules separately. Run the portable suites without a handset checkout. Add clean macOS and Linux builds, then evaluate Windows file APIs and toolchain support.
+ Validate file compatibility, reopen, flush failures, crash recovery and limits on each claimed platform. Distinguish emulator evidence from physical storage results.

== Evidence for every milestone
Use encrypted PTree LPS3 with LZ4, AES-256-GCM and adaptive 32-page retention as the performance control. Change one factor at a time. Rotate fresh trials over identical data. Record configuration, data shape, p50, p95, full sequence time, live and reserved RAM, Lua heap, process RSS, disk length and bytes written. Explain variance and unknowns.

Run relevant provider regressions and recovery tests before adoption. Test cleanup deadlines and residual copies for security changes. Update requirements, architecture, developer guidance and measurements in Typst. Publish capabilities by provider and platform. A successful host test alone cannot qualify a handset build.


== Lua value coverage

Classic and binary legacy records support IEEE binary64 floats as values. Compact records support a declared float field. Define and test a migration and compatibility contract before expanding integer values to the native Lua width or introducing float and wider integer keys. Specify Lua numeric equality, ordering across subtypes, signed zero, NaN and uniqueness before enabling numeric index changes. Design opt-in, versioned adapters for selected C scalars and application-defined userdata. An adapter should persist a portable Lua representation under a stable type identifier and reconstruct a new object through an explicitly registered decoder. Define validation, unknown-type and version handling, payload limits, and adapter admission for restricted security profiles. Start with a value object such as a C-backed timestamp. Live handles, process-local pointers, functions and coroutines require application-level reconstruction using stable descriptors.
