#import "style.typ": *
#show: template.with("Sensitive session study", version:"Host prototype")

= Independent Lua session
The host fixture seeds a disposable encrypted LPS3 tree in a separate ordinary state. A fresh Lua 5.4.8 VM loads embedded SDK code and opens a Private owner with a test key reference, LZ4 and a 32-page cache ceiling. One fixed principal and generation can request one projected read. Only a boolean crosses the boundary. The fixture checks authority on entry and delivery. The host serializes retirement, records checked close and reconciliation outcomes, closes Lua with its allocator still valid, and wipes the entire arena. Failed retirement quarantines the session. Production hosts must also prevent reassignment of unverified storage.

The Lua arena reserves 1 MiB plus counters separately from the 384 KiB native pool. This is an experimental size. Only Lua allocator traffic is capped. Stack, provider, library and transport allocations require independent accounting. The host bypasses linker placement checks. Public Sensitive and Secret remain unavailable.

== Allocation and failure tests
The allocator rounds to maximum alignment and searches free headers for the smallest fitting block. It splits usable remainders, coalesces neighbours and wipes discarded tails and released capacity. Growth reserves a replacement before touching the original. A split immediately before the old allocation can change its backward link, so release rereads that header. A regression reproduced the stale link in the original probe.

Run `bash scripts/check-sensitive.sh` with the native study dependencies prepared. Require 6,000 deterministic allocation changes, intact data after failed growth, aligned blocks, consistent free links, zero slack and free payloads, and complete coalescence. Run both collectors under ASan and UBSan with 1,000 repeated reads. Check a reachable marker survives collection, an unreachable marker disappears after two forced collections, and both regions clear at end. Inject startup and request exhaustion, stale generation, delivery revocation, key loss, idle retirement and sync failure. Check repeated retirement and absence of stale success. Marker scans describe only the searched bytes.

#pagebreak()
= Matched encrypted reads
Exploratory Mac arm64 results on base revision `2b2d3c1a` with local changes, Apple clang 21 at `-O2`. Run `python3 scripts/sensitive.py profile` on an idle host. Eight rotations of four fresh processes each used the same projected row for 1,000 requests. Each arm ran in every position twice. The heap control uses ordinary realloc. The arena includes wiping and temporary duplication on growth. Seeding precedes timing. Opening includes loading the embedded SDK. Two forced collections after the timed work measure retained bytes before checked close. Close includes native pool verification and arena wiping where applicable.

#table(columns:(1.7fr,1fr,1fr,1fr,1fr,1fr),
[*VM*],[*Open ms*],[*Work ms*],[*Close ms*],[*Peak B*],[*End B*],
[Heap inc],[1.45],[23.10],[0.308],[545640],[435946],
[Arena inc],[2.42],[70.58],[0.657],[545640],[435946],
[Heap gen],[1.41],[22.82],[0.319],[536677],[444384],
[Arena gen],[2.45],[96.44],[0.664],[537333],[415076])

Values are process medians. End bytes precede forced collection. All arms retained 265,006 bytes afterward. Arena work took 3.06 times the incremental heap control and 4.23 times the generational control. The original linear scan took 1,276 and 1,142 ms respectively. A first-fit list in release order failed a generational run after 481 successful reads. Best fit completed all trials. Its longest observed searches inspected 277 incremental and 1,005 generational free headers.

#table(columns:(1.7fr,1fr,1fr,1fr,1fr,1fr),
[*VM*],[*Entries*],[*p50*],[*p95*],[*p99*],[*Worst*],
[Heap inc],[55],[46],[54],[72.5],[107],
[Arena inc],[55],[129],[143],[153.5],[170],
[Heap gen],[230],[9],[10.5],[15],[67],
[Arena gen],[230],[28],[34],[43],[170])

Pause times in microseconds use outermost step and full collection hooks during requests. Percentiles are medians of per-process nearest ranks. Worst is the largest observed pause. Hooks add overhead. Raw rows and build details are in `build/sensitive` after profiling.

Incremental minimized bounded elapsed time. Generational reduced typical pauses. Neither imposes an erasure deadline or isolates memory. Keep both stock choices pending a concrete unmet latency or capacity requirement. Confirm real workloads, physical placement, worker cleanup, access restrictions and revocation latency before public admission.
