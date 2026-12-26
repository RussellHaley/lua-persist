#import "style.typ": *
#show: template.with("Seven storage paths")
= Matched workloads
The baseline was captured before engine changes. Seven trials rotated each engine through every position on the same host. Each trial used a fresh process, fresh database and disposable key. Timings include application validation. No device performance is inferred.

C SQL and Lua SQL use prepared relational SQLite statements. LuaPersist uses the same compact field declarations on SQLite, LMDB and three configurations of the native tree. The final two add packing with LZ4, then AES-256-GCM. All paths index phone numbers and message timestamps. LuaPersist maintains additional revision and reaction metadata.

Every path uses the same 64-entry pool of 96-byte bodies, loaded before timing. One quarter are hexadecimal data and the others are short, space-padded messages. This repeated pool favors compression. Each run writes 1,000 contacts, 10,000 messages and 1,000 jobs in groups of 25, then reopens. It verifies 500 dispersed message reads, 300 indexed phone lookups, 100 latest-20 windows and 100 peer-only windows. Finally it updates 100 messages, queues 50 jobs, reopens, processes them and verifies the persisted counts after another reopen.

== Baseline medians in microseconds
#include "seven-before.typ"
== Effect of each pass
#include "seven-stages.typ"

#note[For the measured LZ4 path, a window of 20 full messages fell from 54.29 to 12.67 µs. That is a 76.7% reduction in median latency. The same query with a peer-only projection fell from 53.96 to 11.75 µs. The largest remaining relative gap is indexed contact lookup.]

#pagebreak()
= What changed
== Pass 1 / Native records and cursor
#include "seven-after.typ"

The Lua-facing native module now encodes compact values directly and validates them while decoding. Unfiltered scalar projections can skip construction of unused fields. The SQLite and tree adapters use this codec. LMDB retains the portable implementation. A read-only tree cursor retains page IDs and offsets for each level across calls. Inside a writer, the previous seek path preserves read-your-writes behavior.

== Pass 2 / Page access
#include "seven-reads.typ"

A committed point read can now borrow a cache slot for the duration of one page access. The second access builds a small directory of offsets, one per 16 entries. A binary search narrows the scan. Four CRC lookup tables process a word at a time with the original checksum format. This pass also removes a redundant key return to Lua. These changes were measured together. The benchmark cannot assign their gains to individual changes.

== Memory through the LZ4 passes
#include "seven-heap.typ"

== Pass 3 / Bounded ordered results
An unfiltered, indexed sort followed by a limit of at most 128 and a table result now crosses the binding once. The tree resolves each secondary reference and decodes either the entire value or the selected field. Functions, filters, active writers and larger windows retain the general path. All three tree configurations use this optimization.

#pagebreak()
= Final performance
== Median latency in microseconds
#include "seven-window.typ"
== 95th percentile in microseconds
#include "seven-tail.typ"
== Other median operations in microseconds
#include "seven-jobs.typ"

Insert 25 and Contacts commit 25 records. Jobs includes a 25-job commit and its receipt. Update, Enqueue and Dispatch operate on a single message or pending batch. Get reads by primary ID. Phone searches by indexed number. Latest 20 returns full rows. Peers 20 returns just the peer values in the same order. Each cell is the median of seven per-process statistics. Each phase comprises 49 processes, giving 196 runs overall. Open and full verification scans are outside timed operations.

The raw C path performs native result checks. Lua SQL materializes Lua values and is the more useful comparison for a Lua app. Its prepared lookup took 3.33 µs for a phone number versus 16.08 µs for Tree LZ4. The latter includes building a filtered query, opening a reader, walking an index, finding a separate record and validating it. The 20-row results repeatedly visit the newest records. They characterize a warm inbox, with no guarantee for arbitrary pages.

#pagebreak()
= Memory and encryption
#include "seven-memory.typ"

Memory and file columns are KiB. Start and final refer to the baseline and last code revisions. RSS is peak process residency. Lua is peak requested interpreter memory. SQL is SQLite managed high water. Dirty is a count of peak staged tree pages. Zero means the counter does not apply. These peaks overlap. They include the common fixture and are sampled before final verification. LMDB uses a 256 MiB virtual map. RSS includes resident mapped pages.

Cortex-M33 compilation puts the tree owner at 105,320 bytes, up 5,136 bytes. Eight 4,120-byte dirty nodes, 12,588 bytes of frame context and 4,128 bytes of LZ4 state bring the estimate to 154,996 bytes before stack, Lua, crypto, allocator and OS costs. The host LZ4 workspace counter was 16,736 bytes. OpenSSL affects host RSS. That increase cannot be applied to the board.

== Cost of AES-256-GCM
In the final trials, adding authentication raised LZ4 median insert latency by 5.2%, single updates by 6.9%, point reads by 11.2% and full windows by 1.7%. The file grew by 37 KiB and host peak RSS by 1,968 KiB. The median issued writes grew from 3,693.5 to 5,206.25 KiB. The separate trace below instruments each successful frame write outside the timing runs.
#include "seven-writes.typ"

All additional traffic in the trace came from branches. Authenticated references carry fresh child nonces and fit fewer children per page. Branches also compress less effectively. The nonce binding remains intact. Issued writes exclude filesystem and flash amplification. They do not measure physical wear.

#pagebreak()
= Device readiness and read priorities
== STM32U5G9 integration
An opt-in lab adapter connects the native frame layer to ST's #link("https://github.com/STMicroelectronics/stm32u5xx-hal-driver/blob/main/Src/stm32u5xx_hal_cryp.c")[CRYP driver] and HAL RNG. Cortex-M33 compilation and a relocatable link resolved the crypto, compression and random-generation functions. The adapter object contained 814 bytes of text with size optimization. Its self-test entry frame was 936 bytes. Neither number includes the HAL, Mbed TLS or the complete call stack.

Before accepting a disposable key the adapter requires a configured RNG and a hardware comparison against Mbed TLS for aligned and partial blocks, authenticated decryption and tag rejection. These checks run on the device. They have not executed here. Production requires protected key custody, arbitration, monotonic timeouts, a trusted recovery policy and real power-cut testing. No phone configuration was changed.

== Remaining read work
+ Measure indexed equality lookup in isolation. Compare a prepared query, a fused lookup returning one record, and a covering index. Include the write and space cost of duplicating any fields.
+ Test cold pages and scrolling across many windows. Measure cache misses, per-read allocations and GC pauses together. The latest-20 p95 of 38.46 µs still exceeds direct Lua SQL at 16.79 µs.
+ Compare the current 16-page cache to smaller alternatives on the board. Keep authenticated reads and corruption checks enabled in every configuration. Record stack and heap watermarks under realistic app load.

== Interpretation
The same application records, indexes, operations, verification and transaction boundaries were used across engines. Internal schema and reaction bookkeeping differ. The trials used a single Apple M4 Max with fresh local stores. File caching, filesystem timing and collection cycles affect results. The C SQL median insert varied from about 252 to 290 µs between passes without changes to SQL. Small differences in write timings warrant a repeat. The fixed body pool makes this a controlled comparison. See the separate storage study for high-entropy data.
