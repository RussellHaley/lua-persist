#import "style.typ": *
#show: template.with("Encrypted native scalability", version:"LPS3")
= A 3 GiB native volume
#note[The SDK stored and verified 1,500,120 rows in one 2,714,857,984-byte encrypted database. The 256-page read workload peaked at 1,114 KiB of tracked native memory from 3,600 through 1,500,120 rows. With the default 16-page cache the largest read workload used 118 KiB of tracked native memory.]

This historical study predates consolidation. See `consolidation.typ` for the current encrypted default and migration procedure. Its 3 GiB ceiling includes working space, indexes, the preceding generation and metadata. The measured file occupied 2.53 GiB and contained 2.10 GiB of payload. The limit is a format boundary. The measured file is the largest populated volume in this study.

== The cost of capacity
Against the previous encrypted build, the new large format took 3.1% more time for the matched workload. A committed row edit rose from 151.13 to 168.33 microseconds at p50. The large seed file grew about 30% for these small compressible messages. Sector rounding and copy-on-write metadata make small transactions and small compressed pages more expensive. The small format was the default for this experiment.

At full test size, recent gets took 1.12 microseconds and dispersed gets took 6.96 microseconds at p50 with 256 pages. At 16 pages those numbers were 3.08 and 7.00. Choose cache size according to reuse. The 90-row insertion workload peaked at 1,319 KiB of native allocations and 621 KiB of Lua allocations, with a maximum of 51 dirty pages. Actual stack use and library internals need a separate board budget.

== Verification beyond the 2 GiB boundary
A separate 2,715,903,488-byte populated file went from OpenSSL on macOS to Mbed TLS on a NuttX simulator built with large-file support. The simulator checked samples across the range, read and updated the last row, then reopened it in a new process. The Mac read the update back. No handset configuration was changed. This establishes interoperability on host-backed storage. It does not measure physical eMMC, microSD, PSRAM, energy or real power-loss behavior.

#pagebreak()
#include "scale-tables.typ"

#pagebreak()
= Storage contract and recovery
The existing allocation table is 32 KiB. Extending the earlier one-byte-per-unit design across 3 GiB at 512 bytes per sector would require 6 MiB for that table alone. LPS3 reuses the same 32 KiB workspace for three metadata directories, two bitmaps and bounded transaction changes. The Cortex-M33 cross-compiled tree owner grew from 106,844 to 107,184 bytes. The 128 dirty-page limit and 4,120-byte dirty node are unchanged.

The volume holds 192 regions of 16 MiB. One encrypted 4096-byte bitmap describes 32,768 sectors. Each extent stays in a single region. Descriptors carry a map slot, nonce, largest free run and high-water mark. The allocator excludes the union of both published generations and pending allocations. It may need to check multiple regions near capacity. The merge and release paths track full-width addresses. A late insert split preserves the populated prefix when a small schema suffix follows the records.

== Publication sequence
+ Write new data from leaves to root. Preserve the current and preceding generation.
+ Stage changed region maps in a third slot, then stage a directory linked to them by authenticated nonces. Sync the medium.
+ Publish one of two authenticated 512-byte markers and sync again. Only then advance the active generation. An uncertain marker write requires reopening and reconciliation.
+ Reuse retired sectors only once neither generation references them. File tail trimming protects both roots. Fixed media never truncate.

On open the engine verifies the publication records, referenced directories and active root. Each loaded page authenticates its frame and must match its parent's nonce. Allocation maps authenticate on demand. Consequently a successful open cannot attest to every byte. A damaged page or map may be discovered later. A bad publication marker fails closed. Rollback of an entire valid volume requires external freshness policy.

== Test evidence
Premature termination on either side of publication recovered the expected generation. Corrupted markers, directories, maps and data were rejected on access. Capacity exhaustion preserved committed rows. A delete, merge, trim and refill cycle went from 181,760 to 47,104 to 173,568 bytes. Fixed-media tests checked guard sectors, duplicate provisioning and failures at both flushes. Sanitizers, cache, core regressions, legacy encrypted recovery and journal replay passed.

#pagebreak()
= Method and reproduction
Apple silicon host, Lua 5.5, compact records, LZ4 and AES-256-GCM. The original build is the encrypted H12 engine. Classic denotes the updated engine using the original disk format. Large denotes LPS3. Both formats use the binary Lua record layout. A synthetic native authority supplies a disposable opaque reference. Key files are confined to designated simulator and test fixtures.

The matched workload uses identical logical records and access sequences across three independently seeded encrypted formats. Nine rotations run each in a fresh process with a 256-page ceiling. Each trial times four groups of 4000 gets plus 100 committed edits. Seed, open, checks and restart are excluded. The table uses median trial totals and medians of within-trial percentiles. The timing differences are indicative, not guaranteed speed changes.

The dense workload uses 64 deterministic high-entropy templates with unique ID suffixes and a 1500-byte payload per row. Adjacent values differ. The engine wrote real rows through the Lua API. Five fresh opens per size each measured three groups of 4000 gets. Recent and repeat use the last 256 IDs. Wide strides across all IDs. The read-memory sample follows all three groups. The original format was measured at 3600 rows, within its 8 MiB ceiling. Host OS caches were left enabled. The main dense file had 2,730,201,088 bytes of filesystem allocation. A full ordered traversal validated every ID and payload in 3.61 seconds. The experiment also performed four rounds of updates across distant regions, purged the cache and reopened.

An initial batch size of 180 exceeded the original engine's dirty-page limit. Both paths use 90 for the comparison. Growing the large file across five stages took 14.18 seconds of timed insertion in a single build. Native peaks exclude stacks and library allocations. Lua includes the workload and templates. Process RSS overlaps both.

Use the matching SDK checkout, staged dependencies, SQL objects, Homebrew libraries and simulator Python environment. The dense tasks require at least 6 GiB of free temporary storage. Generated tables refresh independently of this interpretation.
```sh
python3 scripts/handoff-replay.py
python3 scripts/scale.py mixed
python3 scripts/scale.py dense
python3 scripts/scale.py check
LP_SANITIZE=1 python3 scripts/scale.py check
bash scripts/scale-device.sh
LP_LARGE_STUDY=1 bash scripts/stage.sh
python3 scripts/scale-sim.py --dense
python3 scripts/scale-results.py
typst compile docs/scalability.typ build/scale/scalability.pdf
```
