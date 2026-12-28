#import "style.typ": *
#show: template.with("Sensitive security mode", version:"0.4 design")

= An authority-scoped Lua state

Sensitive is available inside a trusted host-created Lua state whose allocator uses an aligned, bounded memory arena. The host owns the memory reservation and serializes use. Ordinary states cannot select Sensitive through `persist.open`. In a Sensitive state, the SDK uses the encrypted LPS3 opaque-key provider and the same allowlisted storage facade as Private. The trusted program handles sensitive intermediate values inside the child state. The host boundary only delivers an approved scalar outcome.

The host must fence grants and schedule retirement on lock, profile switch or revocation. Retirement attempts checked storage shutdown, closes the Lua state and wipes its arena. A failed storage shutdown may require reconciliation even after the memory is cleared. The host chooses incremental or generational collection, using the modes in the #link("https://www.lua.org/manual/5.5/manual.html#lua_gc")[Lua reference manual], when constructing the state. The owner reports the effective mode in `capabilities().gcMode` and a performance and memory warning in `capabilities().securityWarning`.

A separate state limits what crosses the host interface. Memory access protection depends on the caller's region and platform. Qualify CPU, DMA and debugger access, native provider buffers, stack, display and result copies separately. Code running in the child must be trusted. Garbage collection can reclaim unreachable objects. Live references retain their values until dropped or the state is destroyed.

== Native host integration

Build the encrypted native provider with `-DLP_SENSITIVE` and link `native/sensitive.c` into the same program or module as `native/lp_native.c`. The interface in `native/sensitive.h` expects a zero-initialized host-owned descriptor and a suitably aligned, exclusively borrowed arena. The host provides the trusted bootstrap and authority callback. On Lua 5.5 it also supplies fresh host entropy for the seed.

The bootstrap opens `security="sensitive"` with an opaque key reference, a live-grant guard and the trusted collection configuration. Select the collector when opening the C session and use SDK `gc` only to assert the expected selection. The bootstrap returns the SDK owner and a trusted dispatcher registered by the host. The C request interface accepts a grant, numeric operation and bounded scalar argument. The final authority callback may vet the bounded scalar result before it crosses the boundary. The SDK and host both check the current authority. Neither callbacks from clients nor executable input cross this interface.

Check the retirement structure before reusing the provider or publishing storage state. A closed Lua state has released and wiped the arena. A checked native owner result with zero flags is separate evidence about storage. Failed or uncertain native shutdown may require reconciliation even though the arena is clear. Reconciliation is monotonic through close and every retirement retry, including committed-but-undelivered mutations and native delivery revocation. Host-provided code must hold all callers to the serialized session contract.

Run `make sensitive-check` on the host for the native session fixture. Verify board memory placement and the handset's lock and grant wiring separately.

== Measured cost of the Astra study

Eight rotated fresh-process trials per arm each performed 1,000 encrypted LPS3 reads with the 32-page native pool. The same Lua runtime and Private read workload ran in an ordinary state and in a state backed by Astra's 1 MiB wiping arena. The study measured entry and exit of collector work separately. Wall-time rows are medians. P95 is the median of the per-process 95th-percentile collector pauses.

#table(columns:(2.15fr,1fr,1fr,1fr,1fr),
[*Measurement*],[*Heap inc.*],[*Arena inc.*],[*Heap gen.*],[*Arena gen.*],
[1,000 reads], [23.10 ms], [70.58 ms], [22.82 ms], [96.44 ms],
[GC pause P95], [54 µs], [143 µs], [10.5 µs], [34 µs],
[Peak live Lua bytes], [545,640], [545,640], [536,677], [537,333],
[Process RSS], [5.70 MiB], [6.43 MiB], [5.81 MiB], [6.44 MiB],
[Dedicated Lua arena], [0], [1 MiB], [0], [1 MiB])

For this workload, incremental offered lower total latency in the bounded arena. Generational reduced the collector's tail pause. Either may be appropriate depending on the host's latency target. Warn users that a bounded wiping allocator may increase CPU time and reserved memory. These host data measure the precursor to the runtime session interface. They do not establish vault or handset timings. The study found no need for a custom collector.

Raw evidence is in `benchmarks/results/sensitive-gc/`. The study fixture is `spec/memguard/sensitive.c` with `scripts/sensitive.py`. Rebuild the historical study with its recorded SDK snapshot, the separately supplied Lua source, LZ4 setup and native host dependencies.

== Current bounded runtime

Read `docs/sensitive04.typ` for the 0.4 host evidence and qualification commands.
The host supplies a serialized session and its own trusted loader. The SDK fixture builds an allowlist of source modules for its encrypted tree and loads only the modules it needs. An application-specific loader must test its own code and schema.

Call `lp_sensitive_get_usage` before retirement to inspect active memory. `live` and `peak` track requested payload. `occupied` and `peak_occupied` include allocation headers and padding. `free_bytes` and `largest_free` refer to reusable payload, excluding free block headers. `last_rejected`, `free_at_rejection` and `largest_at_rejection` capture the latest failed allocation attempt, even if Lua recovered later. The counters `gc_steps` and `full_collections` include explicit runtime and fixture work only. A closed session retains its final statistics. Recompile all consumers of the native structures after this update.

== Earlier native runtime profile

Run `make sensitive-profile` for eight fresh-process trials per collector of the `native/sensitive.c` interface. The profile measures open, denial, 1,000 projected reads, 100 alternating revision-checked updates, checked retirement and final reopen verification. It uses an explicit 8 MiB host-only arena and records reserved, live, peak, rejected and longest-scan metrics in `build/sensitive/runtime-trials.csv`.

Median incremental results were 7.543 ms open, 78.250 µs point, 179.292 µs update and 2.534 ms close, with 1.080 MiB arena peak. Generational results were 7.522 ms open, 101.250 µs point, 260.229 µs update and 2.480 ms close, with 1.061 MiB arena peak. These historical host measurements preceded the 0.4 allocator and bundle changes.

The 1 MiB correctness arena did not sustain the 100-update profile. One incremental run aborted on iteration 7 with 725,663 live bytes and 42 rejected allocations; another reached iteration 37. The larger profile arena completed, but fragmentation and transient growth still prevent inferring a safe capacity from median peak alone. Size the real operation mix with failure and fragmentation tests. See `security-benchmark.typ` for the contract and Standard/Private/Secret comparison.
