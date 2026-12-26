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
