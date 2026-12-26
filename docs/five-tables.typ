#import "style.typ": note
#pagebreak()
= Base workload
Latency in microseconds. Each cell is the median of five within-run percentiles. LP denotes LuaPersist. A batch contains 25 records. The job batch also executes one acknowledgement transaction.
== Median latency
#table(columns: (1.4fr,1fr,1fr,1fr,1fr,1fr),
[*Operation*],[*C SQL*],[*Lua SQL*],[*LP SQLite*],[*LP LMDB*],[*LP Tree*],
[25 contacts],[221.54],[211.25],[579.79],[403.62],[505.04],
[25 messages],[290.54],[295.58],[772.50],[477.58],[685.00],
[25 jobs + ack],[432.67],[398.00],[955.50],[580.62],[772.71],
[Message ID],[3.12],[3.58],[9.17],[5.92],[20.54],
[Phone index],[2.75],[3.21],[13.75],[9.88],[28.38],
[Latest 20],[4.75],[8.46],[67.21],[58.04],[67.92],
[Flag update],[180.33],[190.83],[271.08],[140.62],[253.75],
[Enqueue],[214.33],[207.25],[291.92],[128.71],[235.21],
[Process + ack],[203.92],[183.58],[257.58],[137.88],[250.92],
)

== 95th percentile
#table(columns: (1.4fr,1fr,1fr,1fr,1fr,1fr),
[*Operation*],[*C SQL*],[*Lua SQL*],[*LP SQLite*],[*LP LMDB*],[*LP Tree*],
[25 contacts],[292.83],[269.75],[679.83],[503.67],[571.79],
[25 messages],[469.33],[448.21],[1006.42],[553.46],[820.54],
[25 jobs + ack],[712.21],[529.12],[1147.75],[673.79],[840.88],
[Message ID],[3.79],[5.17],[15.46],[8.21],[29.00],
[Phone index],[3.33],[4.00],[21.04],[14.67],[42.88],
[Latest 20],[5.33],[13.58],[97.71],[86.08],[100.62],
[Flag update],[213.54],[294.79],[391.33],[174.83],[310.17],
[Enqueue],[260.04],[330.04],[414.00],[168.96],[279.38],
[Process + ack],[317.54],[232.08],[344.54],[177.67],[323.04],
)

The raw CSV contains maxima, total timed nanoseconds and sample counts per trial. Timings include checking the returned fields. Setup, closing, recovery and the final audit are outside the operation timers.
#pagebreak()
= Base overhead and memory
== End-to-end ratios for the SQLite paths
Ratios divide median latencies. The final column subtracts direct Lua SQL from LP SQLite in microseconds. A ratio below one indicates lower latency.
#table(columns: (1.4fr,1fr,1fr,1fr,1fr),
[*Operation*],[*Lua / C*],[*LP / Lua*],[*LP / C*],[*Δ µs*],
[25 contacts],[0.95×],[2.74×],[2.62×],[+368.54],
[25 messages],[1.02×],[2.61×],[2.66×],[+476.92],
[25 jobs + ack],[0.92×],[2.40×],[2.21×],[+557.50],
[Message ID],[1.15×],[2.56×],[2.93×],[+5.58],
[Phone index],[1.17×],[4.28×],[5.00×],[+10.54],
[Latest 20],[1.78×],[7.95×],[14.15×],[+58.75],
[Flag update],[1.06×],[1.42×],[1.50×],[+80.25],
[Enqueue],[0.97×],[1.41×],[1.36×],[+84.67],
[Process + ack],[0.90×],[1.40×],[1.26×],[+74.00],
)

== Resource use
RSS is process peak resident memory in MiB, shown as the median and maximum of five runs. Lua and SQL are median allocator peaks in KiB. File is median final main database size in MiB.
#table(columns: (1.25fr,1fr,1fr,1fr,1fr,1fr),
[*Path*],[*RSS*],[*Max RSS*],[*Lua*],[*SQL*],[*File*],
[C SQL],[2.73],[2.89],[–],[165.7],[1.28],
[Lua SQL],[3.39],[3.52],[106.2],[165.7],[1.28],
[LP SQLite],[3.95],[4.11],[433.0],[143.4],[3.75],
[LP LMDB],[7.67],[7.69],[534.4],[–],[4.81],
[LP Tree],[3.12],[3.23],[433.7],[–],[5.81],
)

The tree reached 48 KiB of dirty page payload in addition to the 64 KiB read cache, 32 KiB allocation map and control structures. LMDB reserves 256 MiB of virtual address space. Resident mapped pages can contribute to RSS. Missing entries indicate an allocator outside that path.
== Timed trace, milliseconds
#table(columns: (1fr,1fr,1fr,1fr,1fr,1fr),
[*Run*],[*C SQL*],[*Lua SQL*],[*LP SQLite*],[*LP LMDB*],[*LP Tree*],
[Min],[188.6],[202.5],[457.5],[274.8],[402.6],
[Median],[242.6],[235.4],[482.0],[300.2],[438.5],
[Max],[265.9],[250.9],[523.0],[362.6],[465.6],
)

Per-run sums of the nine operation totals. Bulk writes dominate this mix. The ranges overlap, so small differences between C and Lua should be treated cautiously.
#pagebreak()
= Large workload
Latency in microseconds. Each cell is the median of five within-run percentiles. LP denotes LuaPersist. A batch contains 25 records. The job batch also executes one acknowledgement transaction.
== Median latency
#table(columns: (1.4fr,1fr,1fr,1fr,1fr,1fr),
[*Operation*],[*C SQL*],[*Lua SQL*],[*LP SQLite*],[*LP LMDB*],[*LP Tree*],
[25 contacts],[228.04],[242.83],[666.54],[433.88],[600.00],
[25 messages],[296.12],[295.12],[815.58],[541.50],[766.96],
[25 jobs + ack],[454.46],[463.46],[1015.75],[683.75],[949.38],
[Message ID],[3.79],[4.12],[10.21],[6.62],[22.62],
[Phone index],[3.29],[3.67],[14.33],[11.17],[34.42],
[Latest 20],[5.04],[9.12],[69.08],[60.04],[70.79],
[Flag update],[202.42],[198.33],[260.75],[234.46],[308.79],
[Enqueue],[221.58],[236.00],[313.29],[213.38],[326.38],
[Process + ack],[218.88],[232.50],[291.46],[174.25],[332.71],
)

== 95th percentile
#table(columns: (1.4fr,1fr,1fr,1fr,1fr,1fr),
[*Operation*],[*C SQL*],[*Lua SQL*],[*LP SQLite*],[*LP LMDB*],[*LP Tree*],
[25 contacts],[314.29],[352.08],[838.25],[533.25],[671.08],
[25 messages],[436.12],[424.25],[3488.25],[652.33],[907.21],
[25 jobs + ack],[2609.25],[678.58],[7356.67],[869.62],[1030.08],
[Message ID],[4.50],[5.62],[17.17],[9.04],[37.83],
[Phone index],[4.04],[5.04],[21.92],[16.58],[51.71],
[Latest 20],[5.67],[14.42],[100.75],[89.96],[103.42],
[Flag update],[260.50],[261.50],[407.54],[275.04],[348.46],
[Enqueue],[321.54],[306.17],[402.54],[246.00],[373.58],
[Process + ack],[265.08],[334.67],[445.25],[205.75],[451.67],
)

The raw CSV contains maxima, total timed nanoseconds and sample counts per trial. Timings include checking the returned fields. Setup, closing, recovery and the final audit are outside the operation timers.
#pagebreak()
= Large overhead and memory
== End-to-end ratios for the SQLite paths
Ratios divide median latencies. The final column subtracts direct Lua SQL from LP SQLite in microseconds. A ratio below one indicates lower latency.
#table(columns: (1.4fr,1fr,1fr,1fr,1fr),
[*Operation*],[*Lua / C*],[*LP / Lua*],[*LP / C*],[*Δ µs*],
[25 contacts],[1.06×],[2.74×],[2.92×],[+423.71],
[25 messages],[1.00×],[2.76×],[2.75×],[+520.46],
[25 jobs + ack],[1.02×],[2.19×],[2.24×],[+552.29],
[Message ID],[1.09×],[2.47×],[2.69×],[+6.08],
[Phone index],[1.11×],[3.91×],[4.36×],[+10.67],
[Latest 20],[1.81×],[7.57×],[13.70×],[+59.96],
[Flag update],[0.98×],[1.31×],[1.29×],[+62.42],
[Enqueue],[1.07×],[1.33×],[1.41×],[+77.29],
[Process + ack],[1.06×],[1.25×],[1.33×],[+58.96],
)

== Resource use
RSS is process peak resident memory in MiB, shown as the median and maximum of five runs. Lua and SQL are median allocator peaks in KiB. File is median final main database size in MiB.
#table(columns: (1.25fr,1fr,1fr,1fr,1fr,1fr),
[*Path*],[*RSS*],[*Max RSS*],[*Lua*],[*SQL*],[*File*],
[C SQL],[2.91],[2.91],[–],[165.7],[14.62],
[Lua SQL],[3.39],[3.53],[103.1],[165.7],[14.62],
[LP SQLite],[4.14],[4.20],[440.1],[143.4],[46.88],
[LP LMDB],[79.58],[79.59],[473.2],[–],[76.53],
[LP Tree],[3.22],[3.36],[439.4],[–],[78.05],
)

The tree reached 64 KiB of dirty page payload in addition to the 64 KiB read cache, 32 KiB allocation map and control structures. LMDB reserves 256 MiB of virtual address space. Resident mapped pages can contribute to RSS. Missing entries indicate an allocator outside that path.
== Timed trace, milliseconds
#table(columns: (1fr,1fr,1fr,1fr,1fr,1fr),
[*Run*],[*C SQL*],[*Lua SQL*],[*LP SQLite*],[*LP LMDB*],[*LP Tree*],
[Min],[4,871.4],[3,513.1],[8,463.6],[5,364.3],[7,300.6],
[Median],[5,527.7],[4,928.6],[14,815.8],[8,405.9],[13,194.9],
[Max],[10,628.9],[9,445.4],[17,270.6],[13,350.4],[13,733.2],
)

Per-run sums of the nine operation totals. Bulk writes dominate this mix. The ranges overlap, so small differences between C and Lua should be treated cautiously.
#pagebreak()
= Where the read time goes
== Same SQLite keys, same records
This follow-up uses a single LuaPersist SQLite store with 10,000 messages. Six rounds rotate three paths. Each path opens and closes a read transaction for each of 500 dispersed IDs. Use these numbers to separate the cost of producing a Lua record from the cost of fetching its bytes.
#table(columns: (1.7fr,1fr,1fr),
[*Path*],[*p50 µs*],[*p95 µs*],
[Encoded KV read],[6.58],[12.85],
[KV read + decode],[8.83],[10.21],
[Collection get],[9.67],[24.48],
)

The first path checks the encoded length. The second also decodes and checks the returned fields. The third calls the public collection method, including its coroutine and error boundary. Use differences as estimates. Allocation, garbage collection and cache effects interact.
== Why the twenty-row view costs more
The relational query orders by the timestamp index and returns twenty complete records through one prepared statement. LuaPersist traverses secondary keys, resolves primary records individually and decodes each record in Lua. Its SQLite adapter seeks again on every cursor step. The two implementations perform different amounts of work for the same visible result.
== Engineering priorities
+ Batch index traversal and row retrieval inside the provider for ordered windows. Keep the same result checks and transaction lifetime.
+ Profile decoding and allocation using the same-store control. Compare a typed projection with full-record materialization.
+ Retain full journal and chain handling on writes. Compare application-specific relational views with LuaPersist before changing the handset storage policy.
#note[These host measurements support API design. Repeat on NuttX with verified numeric widths, application memory budgets and representative media before choosing the handset provider.]
