#import "style.typ": *
#show: template.with("Trusted idle cleanup benchmark", version:"LPS3 / RC4")
= Host worker retirement on encrypted LPS3

The baseline calls the original trusted owner `syncAndClose()` at idle.
The candidate calls `retire()` at the same point. In each arm the grant is
invalidated before the close and the host uses a still-valid storage key.
After each close, the next owner opens the same store through the sole
32-page native pool. A separate reopen verifies the hundred updated records
and the final row count. Cleanup executes without a follow-up client request.

== Latency

#table(columns: (2fr, 1fr, 1fr, 1fr, 1fr),
  [*Operation*], [*Baseline median*], [*Candidate median*], [*Baseline P95*], [*Candidate P95*],
  [Policy read], [32.04 µs], [32.63 µs], [75.50 µs], [77.42 µs],
  [Policy update], [155.50 µs], [156.42 µs], [199.46 µs], [194.58 µs],
  [Idle cleanup], [137.21 µs], [139.08 µs], [156.29 µs], [157.21 µs],
)
Each cell is the median of the corresponding percentile from seven fresh
processes. The idle cleanup median increased by 1.88 µs in this run. The
benchmark starts its timer at owner dispatch. It excludes the time a handset
takes to receive the lock event and schedule the worker.

== Memory and disk

#table(columns: (2fr, 1fr, 1fr),
  [*Metric*], [*Baseline*], [*Candidate*],
  [Peak native allocation], [139,736 B], [139,736 B],
  [Peak Lua allocations], [591,080 B], [619,200 B],
  [Peak process RSS], [6,684,672 B], [6,717,440 B],
  [Reserved native pool], [384 KiB], [384 KiB],
  [Final logical file length], [87,552 B], [87,552 B],
)
Process and allocator values are medians of trial peaks. Native peaks come
from cache statistics before cleanup. Lua peaks come from the metered Lua
allocator. RSS includes the runner, libraries, seed and verification work,
and it overlaps those allocation figures.

== Reproduce

Run `make host` then `python3 benchmarks/retire.py --baseline 4159055` from a
quiet checkout. The study uses the same encrypted LPS3, LZ4 and RAM32 host
module and runner in both arms. Each process seeds a fresh 1,000-row
synthetic store with a disposable key. It then runs 100 cycles of one
authorized read, one committed update and idle cleanup after invalidating
the grant. Arm order alternates across the seven pairs. Raw timing and
allocation evidence and source hashes are in `benchmarks/results/retire/`.

The native revoked-key release path and reentrant delivery fencing are
covered by separate correctness fixtures. These measurements cover the
checked-close path on a host. Device scheduling, physical isolation and
hardware durability require separate qualification.
