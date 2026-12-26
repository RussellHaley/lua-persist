#import "style.typ": *
#show: template.with("Offline index maintenance", version:"0.3 RC3")
= Frozen replacement
The implementation adds a single-collection maintenance coordinator and a
separate read-only auditor. The host retains authority over activation.
The Astra review is preserved in `index-maintenance-review.typ`.

== Verification
The host fixtures exercise classic-to-binary replacement, compound and
covering indexes, signed IDs, embedded zero bytes, counts and reopened
checkpoints. Fault fixtures cover missing, swapped and malformed entries,
incorrect counts, primary and slot corruption, lost acknowledgements and
failed close. The encrypted RAM32 host pool fixture checks exclusive ownership.

== Limits
The SDK requires host fencing, stable physical identity and a protected
storage reservation. It cannot establish these from two file handles.
Multi-collection generations, journalled stores and policy wrappers require
separate coordination. A link validator must be bounded and read-only.
Logical budgets exclude provider bookkeeping and do not bound allocator
overhead. The provider controls actual synchronization and recovery.

== Study
The separate maintenance driver uses encrypted LPS3, LZ4 and the RAM32 pool.
The standard CRUD benchmark contract remains unchanged. Timing requires an
exclusive benchmark window. Hardware power-loss and physical write wear
require board qualification.

#pagebreak()
= Host study · 26 December 2026
The separate study used encrypted LPS3 with AES-256-GCM, LZ4, the 32-page
adaptive RAM32 pool and a 34-page dirty limit. It seeded messages in 25-row
transactions, then added a compact peer/stamp index to a fresh candidate.
The source was frozen throughout. Both runs used 20-row, 100-visit and
262,144-byte limits. The first version checked links one row per reopen.
The second batched link checks within the same limits.

#table(columns:(1fr,1fr,1fr,1fr,1fr), inset:4pt,
  [Measure], [10k before], [10k after], [100k before], [100k after],
  [Downtime, s], [27.16], [6.21], [271.98], [60.05],
  [Steps], [24,506], [5,506], [245,006], [55,006],
  [Native peak, bytes], [176,816], [176,816], [238,616], [238,616],
  [Lua sample peak, bytes], [553,123], [549,927], [546,273], [548,282],
  [Child RSS peak, bytes], [6,963,200], [6,995,968], [6,897,664], [6,930,432],
  [Initial disk, bytes], [562,176], [562,688], [5,212,160], [5,214,208],
  [Final combined disk, bytes], [1,399,296], [1,407,488], [12,575,744], [12,570,624],
  [Peak scratch, bytes], [837,120], [844,800], [7,363,584], [7,356,416],
  [Engine bytes reported], [252,856,320], [58,295,296], [2,437,606,400], [589,177,856],
)
The 100k wall time fell by approximately 78%. The main saving came from
avoiding one pair of reopen cycles per link. The native peak remained
unchanged in this sample. The reported engine byte counter is not physical
storage wear. The raw phase timestamps are cumulative microseconds from
maintenance start. Copy, primary audit, link checks, primary scan and index
scan each have separate boundaries. A second audit follows reopening.

Raw results are in `benchmarks/offline-results`. The before revision is
`6f56c3c` and the after revision is `9c0c8a9`. Each size has one trial per
version. RSS is the maximum across child processes including seeding. Lua
heap is sampled at close. Disk is sampled every 50 ms and can miss short
peaks. Downtime includes process startup and verification. This study has
no foreground queue, reactive journal, concurrent writers or physical
power cuts. It measures a frozen single-collection host workflow. The
standard CRUD contract and its published results remain unchanged.
