#import "style.typ": *
#show: template.with("Sensitive memory", version:"0.4.0-dev")
#let tag(t) = text(fill:accent, weight:"bold")[#t]
= Sizing a Sensitive session

#note[*Start board testing at 448 KiB for the Lua arena.* On this host it used 56% less arena memory than 1 MiB and took 6% more CPU time. The smaller 372 KiB configuration also completed every check, but took 30% more CPU time than 448 KiB.]

== Eight encrypted memory budgets
Each budget covered 32 fresh sessions across Mbed TLS and OpenSSL, incremental and generational collection, and eight repetitions. Each session opened a store, denied 1,000 requests, read a projected row 1,000 times, committed 100 revision-checked updates and retired. A trusted reopen checked the visible and hidden values. All 256 sessions completed without an allocation rejection.

#table(columns:(0.84fr,0.91fr,0.88fr,1.26fr,1.26fr,1.05fr), align:(left,right,right,right,right,right),
  table.header([*Arena* \ KiB], [*Peak* \ KiB], [*CPU* \ ms], [*Read µs* \ p50 / p99], [*Update µs* \ p50 / p99], [*Full GC* \ calls]),
  [372], [349.3], [68.25], [53 / 71], [136 / 210.5], [1,107],
  [384], [359.5], [68.24], [53 / 71], [136.5 / 206.5], [607–1,107],
  [416], [385.7], [54.25], [35.5 / 75.5], [135 / 204.5], [10–221],
  [#tag[448]], [#tag[400.4]], [#tag[52.62]], [#tag[35.5 / 63.5]], [#tag[126.5 / 195.5]], [#tag[3–4]],
  [512], [466.6], [52.74], [36 / 63.5], [126.5 / 194], [1–2],
  [768], [562.7], [50.13], [30 / 105.5], [122.5 / 213.5], [1],
  [1,024], [813.5], [49.51], [30 / 115.5], [118 / 266.5], [1],
  [2,048], [842.6], [49.25], [29.5 / 112.5], [119.5 / 273.5], [1],
)

Peak is the largest occupied span total, including live headers and padding. CPU is median process time summed across the five phases for each session. Latencies are medians of per-session wall-clock percentiles. Full GC counts explicit full collections, including startup. Lua can also collect independently.

== Why the floor matters
At 368 KiB all 24 security runs hit an unexpected allocator rejection before the final authorization check. At 372 KiB all 24 passed. Each process checks both collectors. This 4 KiB boundary belongs to the tested code, row shape, compiler and operation sequence. A different application can need more room.

The native encrypted RAM32 pool has its own 384 KiB reservation. With a 448 KiB arena the two reservations total *832 KiB*. Also budget the descriptor, stacks, host, crypto provider, external copies and hardware alignment. The host keeps control of arena size and collector selection.

== Security checks at the boundary
Each combined session exercises a denied token, a read, a deliberate allocation failure or a control read, a recovery read, two conditional changes and a lock during delivery. The host must see the final authorization check, suppress delivery, preserve reconciliation and verify the stored fields on reopen. Separate tests retain the original failure and update sequences.

The allocator suite checks 20,000 randomized operations as well as fragmented free space, in-place growth, failed resizing and erasure. The 372 KiB run also passed address and undefined-behavior sanitizers.

#pagebreak()
= What changed and what it cost

== Matched comparison at 2 MiB
The old 1 MiB runtime could fail during routine reads. Both versions therefore ran with the same 2 MiB limit. Each used 32 sessions with alternating run order, identical operations, CPU timing and result checks. The baseline is the uncommitted 0.4 checkout before this work.

#table(columns:(1.75fr,1fr,1fr,1fr), align:(left,right,right,right),
  table.header([*Metric*],[*Before*],[*After*],[*Reduction*]),
  [Session CPU], [140.30 ms], [49.57 ms], [64.7%],
  [Read p50 / p99], [105 / 214.5 µs], [30 / 117 µs], [71% / 45%],
  [Update p50 / p99], [257.5 / 421 µs], [123.5 / 257.5 µs], [52% / 39%],
  [Open p50], [6.89 ms], [2.60 ms], [62%],
  [Longest free-list search], [1,274 blocks], [95 blocks], [93%],
)

== How the runtime handles pressure
*Allocator.* A 16-byte header, size-based free lists and growth into a free neighbour reduce copying and search work. Shrink, release and retirement retain explicit wipes. A failed resize preserves the original allocation. Usage now reports physical occupancy, the largest free block and the most recent rejection.

*Collection.* The runtime collects after bootstrap. Before delivery it requests a step below 256 KiB of reusable payload and a full collection below 44 KiB. This work runs under protected calls with the session busy. Authorization still gates every result. In a separate 1 MiB comparison, request pacing moved median CPU from 48.46 to 48.57 ms. At 448 KiB all 16 exploratory runs without request pacing failed. No timing bound is implied.

*Trusted code.* The fixture embeds 14 of 36 SDK modules. The loader accepts only embedded text from its allowlist and caches it per launch. It collects parser garbage during tight bootstrap. Embedded module source fell from 234,312 to 129,468 bytes. Measure your own bootstrap separately.

*Target size.* The Cortex-M33 object grew from 4,683 to 4,963 bytes at `-Os`. The session descriptor grew from 136 to 304 bytes. The request function’s static frame grew by 8 bytes. Recompile native callers. These figures exclude the rest of the firmware.

== Reproduction
On the measured macOS ARM64 host with Lua 5.5.1, use the following commands from the SDK root. Results go to `build/sensitive/qualification-trials.csv`. Verify memory placement, real workloads and timing on the intended board.

```sh
make sensitive-check
source platform/host/env.sh
python3 -B scripts/sensitive-runtime.py qualify --trials 8 \
  --budgets-kib 372 384 416 448 512 768 1024 2048
```

