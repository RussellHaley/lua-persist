#import "style.typ": *
#show: template.with("Storage adapters and reads")
= Ordered reads through 10,000 rows
The 128-row boundary previously sent larger requests back through the Lua visitor. Eligible ordered materializations now use the native cursor throughout. Reverse traversal uses sparse page offsets. Integer keys change sign order in one pack operation. Hardware CRC32 on little-endian AArch64 uses the existing IEEE checksum and omits the software tables. The Cortex-M33 build retains portable checksums.

== LZ4 controlled stages in microseconds
#include "media-stages.typ"
Before is the previous engine. Storage isolates the adapter change. Portable adds the query and traversal changes with software checksums. ARM CRC enables the host instruction path. Portable 10,000-row time fell from about 16.1 to 7.0 ms. The big improvement to dispersed single-record reads depends on the host CRC path.

== Same newest records in descending order
#include "media-sizes.typ"

Gets materializes one result table with separate primary gets. Bulk uses one ordered query. Peer projects only the peer field. Each streams detached rows through a callback. KiB columns are whole Lua heap peaks within a measurement phase. The 10,000-row table can exceed the handset memory budget. Prefer streaming for exports and small ordered windows for display.

#pagebreak()
= Comparisons
== Ordered materialization in microseconds
#include "media-paths.typ"
The dedicated test uses 10,000 messages, one timestamp index, 1,000 contacts and 64 repeated 96-byte bodies. Each variant runs in nine fresh processes in rotated order. A full collection precedes each phase. Each result is the median of the process p50 values. Repeat counts fall from 25 to two as windows grow. Small differences deserve caution. C materializes structs and Lua returns detached tables. Validation is timed. Cache state, collector timing and host scheduling all matter.

== Matched seven-path workload
#include "media-matched.typ"

Latency columns use microseconds, with p50 unless marked. The original mixed workload adds durable jobs, edits, queue processing and restarts. Seven rotated runs per path use the installed Lua 5.5.1. The dedicated size sweep uses instrumented Lua 5.4.8. RSS includes shared libraries. All performance figures use host files. No cold card timing, eMMC endurance or STM32 speed follows from these measurements.

Run `make media`. Results live in `build/media/read.csv` and `build/seven/media.csv`. The checks in `make seven-check` exercise block and NOR callbacks in memory and verify failed barriers, missing media, guard ranges, authenticated frames, recovery and Lua reopen.
