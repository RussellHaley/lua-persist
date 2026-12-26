#import "style.typ": *
#show: template.with("Memory security review", version:"LPS3 / RC3")
= What the SDK protects today
#note[*Decision proposed.* Keep native buffer clearing for every encrypted owner. Tie cleanup to loss of authority. Prototype a separate Lua state for sensitive work. Keep long-lived secrets behind provider operations. The SDK admits Standard and restricted Private operations. A trusted host can opt into the Sensitive session or the Secret provider interface. See `private-mode.typ`, `sensitive-mode.typ` and `secret-mode.typ` for their contracts and evidence.]

== Evidence from an encrypted owner
A host test followed a synthetic 16-byte marker in one private 384 KiB pool. The Lua caller kept the first result throughout. The policy denied a later request before the provider could check the revoked key.
#table(columns:(2.5fr,1fr,1fr),
[*Checkpoint*],[*Pool hits*],[*Lua row*],
[Read returned],[3],[Readable],
[Request denied, then key revoked while idle],[3],[Readable],
[Provider next observed revocation],[0],[Readable],
[Owner closed and collection requested],[0],[Readable])
On release the fixture verified every byte of the pool was zero. Earlier tests found two marker copies after the old page-only purge. Extended clearing removed both. An absent marker only describes the bytes searched. A privileged reader inside the active worker can still see live plaintext.

== Current controls and boundaries
- The native framed engine clears cached pages, frame plaintext, wire, scratch and LZ4 state on purge. Between transactions and outside dispatch, the owner can request this with `db:cacheLimit(pages, true)`. The owner can refill the cache. Key invalidation and consumer cleanup remain separate.
- The opt-in `LP_INTERNAL_RAM32` build reserves 384 KiB for one native owner, caps the cache at 32 pages and admits 34 dirty pages. Final release wipes the pool. Lua, worker stack, device buffers and crypto provider memory require separate budgets. This build does not establish hardware access control.
- Pausing a subscription retains previous values. Closing it drops its previous snapshot and closes a suspended coroutine. Copies already delivered may outlive both. See `persist/observe.lua`, `native/tree.c` and `native/lp_native.c`.

#pagebreak()
= Which costs are worth paying?
All figures below are historical Mac measurements with encrypted LPS3, LZ4 and 100,000 records. Compare within each row. Each study used its own controls. Performance on physical boards remains open.
#table(columns:(1.2fr,1.5fr,1.55fr),
[*Control*],[*Observed cost*],[*Recommendation*],
[Extended clearing],[Pool purge 34.65 → 38.94 µs. Mixed 62.31 → 62.83 ms.],[Keep enabled. The measured residue was real.],
[32-page pool plus clearing],[Live native peak 1,114 → 203 KiB. Mixed 46.03 → 62.83 ms.],[Choose by protected capacity and transaction needs. Reserve all 384 KiB.],
[Adaptive branch preference],[32-page random p50 5.17 → 2.88 µs. Mixed 62.62 → 59.98 ms.],[Keep in bounded build. Index keys also need cleanup.],
[Wipe released Lua blocks],[256-page control 46.70 → 51.28 ms, up 9.8%.],[Prototype for a dedicated state. This used ordinary malloc with wiping.],
[Frequent cache and workspace purge],[16-page pool 76.11 → 81.03 ms every 100 operations. Phase purge 76.46 ms.],[Prefer authorization boundaries. Operation counts give no deadline when idle.])
The allocator experiment copied on resize and wiped old allocations. A production arena, VM creation, restricted bindings and state teardown were outside that measurement. Never add these percentages to forecast a combined profile. The cap accounted for most of the measured slowdown. Increasing page count within a verified internal region changes capacity and exposure, with no automatic change in access rights.

== Evidence trail
See `memory-hardening.typ` for the allocator and purge intervals, `ram32.typ` for the implementation controls, and `branch-cache.typ` including `branch-hardening.typ` for the final cache and revocation tests. The broader seven-provider results use a different workload. No new benchmarks were run for this review.

#pagebreak()
= Proposed security profiles
#note[Separate policy from tuning. The authority sets a minimum profile by collection and operation. A caller may request stronger handling. Reject unsupported requirements before reading. Never silently downgrade or spill sensitive memory into an ordinary heap.]
#table(columns:(1fr,1.8fr,1.65fr),
[*Profile*],[*Permitted results*],[*Lifetime and ownership*],
[Standard],[Ordinary records for authorized consumers. Example: public catalog.],[Regular Lua state. Keep native wiping and normal close checks.],
[Private],[Allowlisted fields for messages and contacts. Prefer counts or IDs for observers.],[Profile-scoped worker. Retire views and pending deliveries on lock, switch or revocation.],
[Sensitive],[Minimum results through a narrow interface. Example: vault operations that require Lua policy.],[Independent state with bounded wiping allocator. Destroy at end of sensitive session or earlier on authority loss.],
[Secret],[Operation result only. Example: request a one-time code using an opaque seed handle.],[Isolated provider owns secret material. No raw key or seed in Lua, observers, logs or ordinary records.])
Keep encryption enabled for personal data in every profile. Scope a cache to one authority domain. If records share physical pages, apply the strongest required handling to those pages or separate the stores. A projection limits what leaves the worker. It cannot prevent adjacent records being decrypted in the same page. The bounded build currently permits one owner, so separate stores require serialized ownership or a separately qualified allocation plan.

== Where to enforce policy
The handset controls authentication, lock, view retirement and delivery. LuaPersist enforces requested capabilities for its own operations and reports cleanup failures. The board controls memory placement and access. Require provider-specific evidence before claiming equivalent guarantees for SQLite, LMDB or other backends. Existing handset pins remain unchanged.

#pagebreak()
= Dedicated Lua state
Use #link("https://www.lua.org/manual/5.5/manual.html#lua_newstate")[lua_newstate] with its own allocator. A #link("https://www.lua.org/manual/5.5/manual.html#lua_newthread")[coroutine] shares the original state. A second state separates object graphs and makes collective teardown possible. Hardware or OS enforcement must separately restrict memory access.

The host feasibility probe and its measured allocator cost are in `secure-state-prototype.typ`. The opt-in Sensitive runtime passes the isolated host checks. Handset integration and physical placement still require qualification.

== Allocation and execution contract
+ Create one state on demand for a sensitive session. Run trusted modules only. Allowlist native bindings. Exclude unrestricted module loading, debugging, file access and diagnostic dumps. Audit direct C allocations separately.
+ Allocate from dedicated internal memory with a hard cap and no fallback. Wipe released blocks and discarded tails on shrink. Preserve the original allocation on failed resize. Include temporary double allocation, alignment and fragmentation in admission tests.
+ Use a small typed request interface. Bind handles to principal, operation and authorization generation. Check before work and again before delivery. Keep secret bytes inside the provider. Minimize copies in request queues, error strings, closures, journals, autosave buffers and display paths.
+ Stop admission and callbacks before teardown. Keep finalizers from publishing data or re-entering an owner. Close the state while its allocator remains valid, then wipe the entire arena before reuse. Clear native scratch, worker stack storage after worker exit and transport buffers separately.

== What remains exposed
Live strings can be read while reachable. Freed objects may wait for collection. A native module can allocate outside the Lua allocator. Copies returned to the UI survive destruction of the source state. A privileged reader in the authorized domain remains a risk. For simple secret operations prefer a narrow native service without a second VM.

== Decision gate
Measure cold start, warm requests, exhaustion, state shutdown, peak internal bytes and time to last observed copy. The earlier 485 KiB Lua peak describes a workload, not the cost of a new state. Compare a minimal native provider, ordinary Lua, wiping Lua and a dedicated bounded state independently.

#pagebreak()
= Hardening plan and acceptance tests
== 1. Revoke while idle
The SDK now provides `owner:retire()` for the trusted policy owner. It closes admission and drives cleanup without another client request when the host schedules it on the owner worker. Host lock-event wiring and retirement of copies held by other components remain integration work. See `developer.typ` for status handling and `idle-cleanup-benchmark.typ` for the encrypted host study.

Invalidate the session generation and block delivery immediately. Schedule cleanup on the serialized owner without waiting for the next request. Close sensitive subscriptions, discard queued results and retire UI references. Reconcile in-flight writes using checked outcomes. Do not replay an uncertain commit. Purge and close when safe. Quarantine an owner on cleanup failure and report it without sensitive values. Never return its pool for reuse until cleared.

Test idle lock, profile switch, revocation during reads and commits, suspended observers and failed sync or close. Verify zero stale deliveries and measure both denial latency and cleanup latency. Include a test where no further client call arrives.

== 2. Reduce residual copies
Wipe invalidated slots left vacant, including branch keys. Audit temporary pages, dirty and rollback buffers, decompression failures, stack copies, Lua exceptions and error exits. Avoid redundant clears on immediate replacement only where full overwrite and failure handling are proven. Test with synthetic markers and full-region checks where possible. Track copies in application caches, pending jobs, traces and rendering buffers.

== 3. Qualify actual isolation
Check linker ranges and boot configuration, worker privileges, unauthorized task and DMA access, debug policy, suspend, reset and retained memory on both chips. Test exhaustion with no external fallback. The #link("https://nuttx.apache.org/docs/latest/guides/programs/protected_build.html")[NuttX flat build] shares one address space. The simulator and synthetic links establish no physical isolation. See `hardware-isolation.typ` for board-specific tests.

== 4. Measure before adoption
Use the encrypted optimized 32-page build as the control. Rotate one change at a time. Report p50 and p95 latency, RAM reserved and live, stack peaks, disk writes and recovery outcomes. Keep cache tuning, encrypted external caching, index rebuild and refresh work separate. Any external cache needs authenticated pages and freshness checks before reuse.
#pagebreak()
= Proposed cache policy
#note[*Security takes precedence.* An application requests capacity. The trusted policy determines permitted placement, plaintext lifetime and limits. The SDK chooses a supported capacity within those constraints. See `docs/roadmap.typ` for sequencing.]

== Admission and reporting
+ Resolve the strongest applicable requirements across the owner, collection, operation and user grant. Treat pages shared by collections according to the most restrictive applicable rule.
+ Check the provider and build capabilities, permitted memory region, available protected budget and policy ceiling. Reserve space for metadata, dirty pages, transforms and other required allocations first. A page count alone does not establish fit.
+ For a preferred ceiling, choose the largest supported limit within all bounds. Report the requested, permitted, effective and currently resident page counts, placement and reason for any reduction to the trusted owner. A hard minimum that cannot fit must fail. Reject unavailable mandatory protection before reading.
+ Apply the same checks to adaptive growth and explicit changes. On authority loss block delivery immediately and retire affected plaintext. On policy tightening quiesce the owner and clear ineligible pages before resuming. Fail closed if the new rules cannot be met.

== Examples for a future provider
#table(columns:(1.1fr,1fr,1fr,2fr),
[*Request*],[*Policy cap*],[*Verified fit*],[*Outcome*],
[256 preferred],[128],[64],[64 pages, capacity limited],
[16 preferred],[32],[32],[16 pages],
[64 minimum],[32],[32],[Reject the request],
[No plaintext cache],[0],[32],[Use a compatible provider or reject])
These are illustrative limits. No profile imposes a universal numeric ceiling. A larger cache is possible when the protected region and policy permit it. The current bounded build still caps at 32 and has no zero-page mode. A secret operation can use a provider handle without exposing the underlying secret to Lua. Prohibit fallback to unprotected memory even under pressure.
