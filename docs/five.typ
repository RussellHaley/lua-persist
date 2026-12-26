#import "style.typ": *
#show: template.with("SQL and LuaPersist")
= The cost of the persistence API

This experiment measures what a Lua application pays to use LuaPersist instead of direct prepared SQL. It compares five paths on the same arm64 Mac. NuttX measurements for two providers remain in the separate storage report.

#table(columns:(1fr,2.8fr),
  [*Path*],[*Work performed*],
  [C SQL],[A standalone C process binds parameters, steps prepared statements and reads result columns into native values.],
  [Lua SQL],[Lua calls a small C binding for the same statements on the same relational schema. Reads return Lua tables.],
  [LP SQLite],[LuaPersist stores encoded records, schema, secondary keys and reaction state in SQLite through its ordered key/value adapter.],
  [LP LMDB],[The same LuaPersist operations use LMDB 0.9.33 and the original binding with an enlarged benchmark map.],
  [LP Tree],[The same LuaPersist operations use the native copy-on-write tree through explicit file reads.],
)
== Choosing a baseline
Use Lua SQL to estimate the end-to-end cost to a Lua application. Use C SQL to estimate the overall cost relative to native work. The Lua-to-C comparison includes iteration, allocation, validation and result conversion. Ratios for LuaPersist also include differences in schema, query plan, indexing, transaction handling and journaling.

#note[The two direct SQL paths implement the durable queue needed by this workload. LuaPersist additionally maintains versioned rule identity, ancestry and budgets. The final page holds the underlying SQLite key/value layout constant to isolate record lookup costs.]

== Trial design
Each of five fresh trials per dataset runs all five paths sequentially. A rotating starting position puts each path in each slot once. Each path has a fresh process and temporary database. All operations use synthetic local data. Timers use the raw monotonic clock. No speed claim extends to physical flash or the STM32U5.
#pagebreak()
= Work and accounting

#table(columns:(1fr,2.6fr),
    [*Stage*],[*Matched application work*],
    [Seed],[Base uses 1,000 contacts, 10,000 messages and 1,000 processed job rows. Large uses 10,000, 100,000 and 100,000. Use a 96-byte message body and commit groups of 25. Each job batch schedules one receipt.],
    [Read],[Reopen. Look up 500 dispersed message IDs and 300 indexed phone numbers. Read 100 descending windows of 20. Check IDs, timestamps, peers, read flags, message bodies and contact fields.],
    [Update],[Mark 100 previously unread messages read, one transaction each.],
    [Queue],[Insert 50 additional jobs with durable pending state in separate transactions. Reopen and require 50 pending batches before processing.],
    [Acknowledge],[Commit a receipt and remove one pending batch atomically, 50 times. Reopen again and check zero pending, all row counts, receipt totals and 100 read flags.],
)
== What differs
Direct SQL uses integer primary keys, phone and time indexes and a queue containing each contiguous batch’s final ID and count. LuaPersist uses its binary codec, primary and secondary key spaces, per-record revisions and full job descriptors. The specific rule only needs the final ID and count. All three SQLite paths link the same SQLite 3.55.0 objects and phone test VFS. They use 4 KiB pages, FULL synchronization, DELETE journaling, a 64 KiB cache target and a 256 KiB SQLite heap ceiling. LMDB uses default synchronous commits. The tree uses two sync barriers.

== Memory accounting
Measure peak RSS using the current process resource counters after the final reopen, before full verification scans. Include runtime, modules, caches and resident file pages. The Lua 5.5.1 runner records live requested bytes via the allocator. SQLite reports its own high-water mark. Memory categories can overlap and peak at different times. Never add them to RSS. The map reservation is virtual. File size excludes temporary journals, LMDB lock files and allocator overhead.

Run `make five` to regenerate trials, the fixed-layout control and report. Raw per-trial CSVs are under `build/five`. Sample metadata is repeated for each operation in a given run.
#pagebreak()
= Time and memory at a glance

Each chart starts at zero and scales to its own maximum. Shorter bars indicate lower costs. Teal marks LuaPersist over SQLite, the path to compare against direct Lua SQL.
#block[
#set par(spacing: 0.61em)
#include "five-summary.typ"
]
#note[The timed trace is write-heavy. Read latencies and individual write costs appear on the following pages. RSS includes resident mapped pages and the host runtime.]
#include "five-tables.typ"
