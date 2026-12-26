#import "style.typ": *
= What the hardening checks found
#note[Service access checks blocked the unauthorized request. The native pool still held plaintext. A lock or profile change needs an independent cleanup path that runs even if no further request arrives.]

== A live owner between requests
An instrumented encrypted owner served a single synthetic record. The test counted occurrences of a 16-byte marker inside the 384 KiB pool. It also held the first authorized result in Lua. The marker was part of an artificial value. The test never inspected another application or unrelated memory.

#table(columns:(2.5fr,1fr,1.2fr),
[*Checkpoint*],[*Pool hits*],[*Held result*],
[Authorized request completed],[3],[Readable],
[New request denied by policy],[3],[Readable],
[Key revoked, worker idle],[3],[Readable],
[Next provider check rejected the key],[0],[Readable],
[Owner closed and Lua GC requested],[0],[Readable])

In the fourth step the test re-enabled policy admission so the provider could observe the already revoked key. The request failed as required. The key check purged cached pages and workspace buffers. The fixture also checked that every byte in the pool was zero after release. A missing marker cannot establish erasure outside this pool.

== What changed with branch preference
Branch pages can contain sensitive index keys and can now stay resident through more leaf churn. A synthetic branch page remained in its slot after logical invalidation at both cache sizes, although lookup could no longer find it. Purge cleared both the base block and any expansion block. Invalidation behavior predates the new policy. The experiment does not establish how often this happens in a live database. The later encrypted frame write path now clears a detached slot. See `native-cache-cleanup.typ` for the synthetic checks and host measurements.

The engine also creates temporary pages and items on the worker stack. The Lua binding copies keys or values into strings. Observers may keep previous snapshots until shutdown. Native pool cleanup cannot erase those copies. Source locations include `native/tree.c`, `native/read.inc`, `native/lp_native.c`, `native/window.inc`, `persist/access.lua` and `persist/observe.lua`.

#pagebreak()
= Recommended hardening order
+ *Handle authority loss while idle.* Have the trusted service block delivery, retire views and invalidate grants immediately. Schedule teardown on the serialized worker independently of request admission. Reconcile pending work and close the inactive owner even if no client returns. Measure time from lock to last accessible copy. The existing owner close can do this once idle. A future trusted purge operation could preserve a usable owner where the key remains valid.
+ *Bound the lifetime of returned values.* Allowlist projections for sensitive collections. Avoid holding full messages in closures, paused subscriptions, UI caches, traces and logs. Use handles for operations that never require plaintext in Lua. Clear every consumer on profile change. Do not treat forced collection as secure erasure.
+ *Reduce native residuals.* Distinguish invalidation without reuse from replacement. Clear detached slot contents when they would otherwise persist. Review stack temporaries and error exits, including Lua exceptions. Test both latency and copied bytes before selecting an implementation. These steps are recommendations only.
+ *Verify actual memory isolation.* Check the board linker map, privileged and nonprivileged access, DMA permissions, worker stack, debug lifecycle and retained memory across reset. The host model and simulator cannot prove isolation. The verified linker test used synthetic memory regions. The handset and both pinned SDK archives are unchanged.

== Reproduction
Run from the SDK root with the benchmark dependencies and simulator environment prepared. The isolated pool probes use only synthetic test data. The ordinary host build has no marker functions.

```sh
bash scripts/tune-check.sh
bash scripts/ram32-eviction.sh
bash scripts/ram32-arm.sh
python3 scripts/checked.py
LP_SANITIZE=1 python3 scripts/ram32.py check
python3 scripts/ram32.py check
LP_RAM32_SIM=1 LP_LARGE_STUDY=1 bash scripts/stage.sh
"$HOME/feature-phone/software/.venv/bin/python" scripts/ram32-sim.py
python3 scripts/ram32.py
python3 scripts/ram32-results.py
python3 scripts/ram32-locality.py
```
