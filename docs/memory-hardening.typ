#import "style.typ": *
#show: template.with("Plaintext lifetime and RAM", version:"LPS3")
= What survives a purge?
This historical study predates the opt-in SDK build. See `ram32.typ` for the implemented pool and current purge behavior.
#note[Keep the U5 as database owner. Test a 384 KiB internal native pool with 32 cache pages and explicit clearing of transform buffers when access ends. A held Lua record remained readable after the database closed. Neither this pool nor storage encryption can prevent observation by a reader inside the authorized memory domain.]

== A controlled lifetime test
The host fixture inserted a synthetic message, read it, purged the native cache, closed the database and requested full Lua garbage collection while holding the result. It counted an exact 16-byte marker only in the private test arena. The table shows occurrences in the owner slot and the remainder of that arena, respectively.

#table(columns:(1.55fr,1fr,1fr,1.2fr),
[*Checkpoint*],[*Ordinary*],[*Extended*],[*Held Lua row*],
[After read],[1 / 2],[1 / 2],[Readable],
[After purge],[0 / 2],[0 / 0],[Readable],
[After checked close and GC],[0 / 0],[0 / 0],[Readable],
[Revocation detected after reopen],[0 / 0],[0 / 0],[Readable])

The pre-change purge cleared page cache blocks. The experiment also cleared the frame plaintext, scratch, wire and LZ4 workspace at purge. The remaining two matches disappeared. The fixture checked zeroed allocations on native release. A missing match says nothing about transformed copies, other memory, stacks, registers, third-party libraries or display buffers. Key revocation took effect at the next SDK check. Retained values still require application cleanup.

== A practical starting budget
The 32-page variant reserved 384 KiB for one native owner. It used 204.92 KiB at peak in the follow-up run. The separate Lua heap reached 481 KiB. Reserve the full native amount when planning. The two alone need about 865 KiB at that measured Lua peak, before allocator metadata, VM growth, stacks, cryptography, OS services or UI. The study pool admits one owner. A migration with two open stores needs a separate budget and a second allocator context.

The unmodified 256-page path remains useful when RAM and exposure policy allow. Avoid a blanket per-record purge. Retire references, quiesce the worker and clear sensitive state on lock, profile change or request completion according to the data's lifetime. Keep especially sensitive values behind purpose-specific handles.

#pagebreak()
= Cost of each policy
#table(columns:(1.6fr,1fr,1fr,1fr,1fr,1fr,1fr),
[*Policy*],[*Total ms*],[*Get µs*],[*Edit µs*],[*Tree KiB*],[*Lua KiB*],[*RSS MiB*],
[Encrypted 256],[46.70],[3.08],[146.33],[1,134.2],[486.3],[7.00],
[Cap 16],[78.60],[6.25],[145.71],[138.5],[481.0],[5.73],
[Pool 16],[76.11],[6.00],[143.25],[138.5],[486.3],[5.77],
[Page purge],[80.48],[5.96],[146.50],[138.5],[480.8],[5.73],
[Add scratch],[81.03],[6.00],[144.71],[138.5],[481.9],[5.77],
[Lua wipe only],[51.28],[3.04],[146.29],[1,134.2],[481.5],[7.05],
[All every 100],[86.15],[6.00],[145.50],[138.5],[486.7],[5.80],
[Phase purge],[76.46],[6.00],[144.63],[138.5],[481.0],[5.75],
[Phase + Lua],[81.81],[6.00],[146.08],[138.5],[481.5],[5.80])

The cap uses the regular heap. Pool 16 supplies the same cap through a fixed arena. Page purge adds a cache clear every 100 operations. Add scratch also clears transform buffers. Phase purge performs both clears once per timed phase. Lua wipe only uses the original cache and a test Lua allocator that copies on resize and clears released storage. This added 9.8% to total time. Its allocator counts simultaneous old and new blocks during resize. Lua objects remain readable while referenced.

== How many pages fit?
#table(columns:(1.6fr,1fr,1fr,1fr,1fr,1fr),
[*Second series*],[*Total ms*],[*Get µs*],[*Edit µs*],[*Tree KiB*],[*Dirty slots*],
[Encrypted 256],[46.64],[3.00],[143.00],[1,134.17],[128],
[Pool 16],[76.23],[5.88],[143.19],[138.55],[48],
[Pool 32],[66.89],[5.96],[143.08],[204.92],[34],
[Pool 48],[67.98],[5.96],[142.83],[271.30],[20])

The three pools clear pages and transform buffers once per phase and use the standard Lua allocator. Pool 32 cut native peak by 81.9% and raised elapsed time by 43.4%. Its scattered gets took nearly twice as long. The difference between 32 and 48 pages is small. Prefer 32 for its additional write capacity. All measured edits needed at most five dirty slots. Stress larger transactions before reducing the production limit.

#pagebreak()
= Evidence and limits
== Host protocol
The first pass rotated nine variants over 27 blocks. The second rotated four over 28 blocks. Each process worked from a fresh copy of one encrypted fixture per series. The 100,000 rows used the binary layout, timestamp index, LZ4 and AES-256-GCM through a test key reference. The workload performed four phases of 4,000 primary reads and 100 individually committed edits. Reads covered recent, repeat, scattered and return traffic. All runs reopened and verified edits. Batch seed, checked shutdown and verification were outside the timed operations. Any scheduled purge was inside. These phases model cleanup frequency and impose no wall-clock bound on exposure.

Tables report the median sum of phase durations, median within-run p50 for scattered reads and edits, and medians of measured high-water marks through the edit phase. RSS includes runtime and libraries. A lazily touched static reservation may consume less RSS than its board budget. Each variant issued 860 KiB for edits. Files were 2,985.5 KiB in the first series and 2,986.5 KiB in the second. See `final-pass.typ` for the separate seven-path comparison.

== Arm object sizing
Both Cortex-M33 and M55 cross-builds at `-Os` measured 107,192 bytes for the owner with its first 16 cache pages, 67,968 per extra group, 12,896 for frame state, 4,128 for LZ4 and 4,120 per dirty node. The largest individual compiler stack entry was 6,152 bytes. Size the worker for complete call chains, interrupts and platform libraries. These probes do not establish a safe stack bound. They omit the board crypto service. The pool uses aligned slots of 112, 16 and 8 KiB for owner and transforms, 68 KiB per additional group and 5 KiB per dirty node. Bookkeeping is separate. Exhausting the pool must fail without borrowing general RAM.

== Reproduction
Run in the SDK with the host native and transform dependencies built. Test sources live under `spec/memguard`. The runner stages variants in `build/memguard`. No handset source or pinned build changes.
```sh
bash scripts/memguard-arm.sh
python3 scripts/memguard.py check
LP_SANITIZE=1 python3 scripts/memguard.py check
python3 scripts/memguard.py
python3 scripts/memguard-results.py
python3 scripts/memguard.py sweep
python3 scripts/memguard-results.py sweep
```
#pagebreak()
#include "hardware-isolation.typ"
