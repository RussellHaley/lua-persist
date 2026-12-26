#import "style.typ": *
#show: template.with("Native API and I/O study",version:"LPS3")
= Encrypted LPS3 tuning
#note[Adopt the checked C boundary, parallel byte reconstruction, compressed branches and allocation-map scan. The combined host workload took 10.4% less time. Dispersed point latency fell 21.1% and individual edit latency fell 11.4%. Tracked native memory remained unchanged.]

#include "tune-tables.typ"

Each row except final changes one thing from base. Timing is the median of 18 rotated trials. Hot and wide represent recent and dispersed single reads. Edit includes a complete transaction. The first timing column sums four read workloads and the committed edits. Write measures native bytes issued per edit. File is logical seed length. Native and Lua are tracked peaks. RSS includes both and library memory. Sub-sector and sub-microsecond variations can reflect allocation placement and timing noise.

== What each change did
- *Hard* validates C input lengths, operation flags and cursor positions. Its 0.6% total difference is small. These tests do not establish a general cost for long cursor traversals.
- *Read* reconstructs adjacent records using parallel byte arithmetic. Decoding the same encrypted pages took less time. Cache-hit latency held steady.
- *Write* considers the existing delta encoding on branch pages when it saves at least one sector. It saved 512 bytes per edit. In isolation, the extra compression trial cost roughly 4 µs per edit.
- *Map* skips uniform 32-bit allocation words when calculating the high-water mark and largest free extent. It reduced CPU work independently of the bytes written.
- *Final* includes all four. The combined build saved 5.5% of native bytes per edit while preserving both publication barriers.

#pagebreak()
= Dispersed edits and compatibility
Eight rotations started from clones of one encrypted baseline file. Each process committed 400 dispersed message body changes, then 400 changes to an indexed timestamp. Every group required 800 synchronizations. The opposite SDK version reopened each resulting file and checked the body, old index absence and new index entry for each edit. These checks cover the preceding LPS3 baseline. LPF1 and LPB2 still require migration.

#table(columns:7,inset:3pt,
[Build],[Field],[p50 µs],[Write KiB],[File KiB],[Native KiB],[Lua KiB],
[Base],[Body],[219.94],[9.035],[3080.5],[1134.17],[476.01],
[Write],[Body],[226.50],[8.54],[3063.5],[1134.17],[476.06],
[Map],[Body],[199.88],[9.032],[3080.5],[1134.17],[476.00],
[Final],[Body],[198.25],[8.54],[3063.5],[1134.17],[476.06],
[Base],[Index],[299.65],[12.727],[3105.0],[1146.24],[476.04],
[Write],[Index],[309.21],[11.736],[3085.0],[1146.24],[476.06],
[Map],[Index],[275.58],[12.727],[3104.5],[1146.24],[476.03],
[Final],[Index],[279.79],[11.736],[3085.0],[1146.24],[476.06])

Native traffic fell 5.5% for dispersed body edits and 7.8% for indexed edits. Physical flash amplification, lifetime and energy still require measurements below the filesystem and device controller. Absolute disk savings depend on key distributions, compression and tree shape.

== Recovery recheck
Six verified copies of a 10,000-row encrypted LPF1 fixture into LPS3 took 219.50 ms at the median. The 493 KiB source remained unchanged. The destination occupied 384 KiB. Peak Lua use was 621 KiB, the sum of native owner peaks was 277 KiB and process RSS was 6.60 MiB. A separate interrupted run resumed successfully. Idle compaction reduced a fragmented 661 KiB file to 68 KiB in 15.83 ms.

The SDK recovered on both sides of marker publication and rejected invalid links on repeat verification. This test covers the database only. Publication of handset credentials and directories requires separate fault injection.

== Native checks and target limits
The C tests exercise negative and oversized lengths, maximum accepted buffers, invalid cursor depth, offsets within a cell and well beyond it, invalid flags, null arguments, abort and reopen. The scalar and vector tests each verified 1024 synthetic allocation maps and variable-width page encodings against simple references. Address and undefined behavior sanitizer checks passed.

The Cortex-M33 build emitted UADD8 and USUB8. Its tree owner remains 107,184 bytes, each dirty node 4,120 bytes. Actual target timing, stack pressure and secure memory placement remain unmeasured. The NuttX simulator read, changed and reopened the last of 1,500,120 records in a 2,709,631,488-byte volume. The Mac host verified the change.

#pagebreak()
= Reproduction
The native study uses Apple silicon, compact binary records, LZ4 and AES-256-GCM with a synthetic native key reference. Each of six independent builds seeds 100,000 messages in transactions of 25. Each trial opens a fresh clone and measures 4000 recent, 4000 repeated, 4000 dispersed and 4000 returning gets plus 100 sequential individual edits. The cache ceiling is 256 pages. Seed, open, assertions and restart verification are outside the timed interval. The compared build order rotates to balance scheduling effects. Only the final isolated runs are reported.

With the existing Mac study dependencies, from the pinned SDK workspace run the following. The replay patches reconstruct the comparison builds from the final sources. Run timing separately from compilation and regression jobs.

```sh
python3 scripts/tune.py replay
python3 scripts/tune.py mixed
python3 scripts/tune-results.py
python3 scripts/tune-scatter.py
bash scripts/tune-check.sh
python3 scripts/tune-contracts.py
python3 scripts/tune-package.py
```

The full check includes six provider suites, 36 RC3 trials, 16 policy cases, failure injection, journal recovery, cache pressure, fixed media guard regions, interrupted migration, key rotation, simulator and cross-reader tests. Logs, measurements and replay inputs accompany the report. The qualification guide describes the two source manifests, callback outcomes and activation constraints.
