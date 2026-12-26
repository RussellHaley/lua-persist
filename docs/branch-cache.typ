#import "style.typ": *
#show: template.with("Branch retention and hardening",version:"LPS3")
= A smaller cache for random reads
#note[The bounded native build now favors branch pages during scattered reads. Reusing a leaf temporarily restores normal eviction. The 384 KiB reservation, on-disk format and public API stay the same. No handset pin changed.]

== Encrypted LPS3 with 100,000 records
#table(columns:(2fr,1fr,1fr,1fr),align:(left,right,right,right),
[*Median metric*],[*256 pages*],[*Old 32*],[*New 32*],
[Mixed total, ms],[45.08],[62.62],[59.98],
[Random get, µs],[2.79],[5.17],[2.88],
[4,000 random gets, ms],[12.49],[18.74],[14.84],
[Random page loads],[4,084],[6,321],[5,014],
[Fixed-stride get, µs],[2.79],[5.67],[5.38],
[Indexed lookup, µs],[9.75],[9.79],[9.65],
[Single edit, µs],[135.90],[133.48],[135.21],
[Live native peak, KiB],[1,114.06],[202.84],[202.84],
[Lua peak, KiB],[474.05],[484.91],[485.31],
[Peak process RSS, MiB],[6.94],[5.97],[5.98])

The reference uses the general build with a 256-page ceiling and extended clearing. Both 32-page builds use the same bounded pool. Against old 32, new 32 cut random-get p50 by 44.4% and random-phase time by 20.8%. Both improved in all 24 blocks. The separate mixed total improved 4.2%. Edits took 1.3% longer at the median. The host's live native allocation increased by eight bytes including alignment. All variants finished at 2,985.5 KiB and issued 860 KiB during edits.

== Why the prototype changed
The original preference preserved too many branches when 90% of requests revisited recent messages. That phase needed 3,406 page loads versus 712 under CLOCK. The final version suspends preference for 16 cache probes on a leaf hit. In the final comparison both variants loaded 712 pages and returned a typical get in 1.00 µs. The 4,000-get total was 6.35 ms versus 6.18 ms, a 2.7% increase. Returning from random to recent records required 18 loads versus 12. Both reached zero loads in the next phase.

The improvement is workload-dependent. Keep the adaptive policy in the bounded build and qualify the real inbox trace on hardware. The following pages cover methodology, the plaintext lifetime review and recommended follow-up work.
#pagebreak()
#include "branch-method.typ"
#pagebreak()
#include "branch-hardening.typ"
