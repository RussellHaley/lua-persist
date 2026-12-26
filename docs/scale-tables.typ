= Matched 100,000-message workload
Time in milliseconds. Positive deltas mean more time than the original encrypted build. Seed file, native and Lua peaks in KiB. RSS in MiB.
#table(columns:(1.4fr,1fr,1fr,1fr,1fr,1fr,1fr,),inset:3pt,
[Format],[Time],[Delta %],[Seed],[Native],[Lua],[RSS],
[original],[45.38],[0.00],[4,656.75],[1,132.91],[466.24],[6.97],
[classic],[46.34],[2.10],[4,656.25],[1,134.16],[459.49],[6.94],
[large],[46.80],[3.12],[6,056.00],[1,134.16],[465.36],[6.92],
)
Median p50 in microseconds. Update is one committed edit.
#table(columns:(1.4fr,1fr,1fr,1fr,1fr,1fr,),inset:3pt,
[Format],[First],[Repeat],[Wide],[Return],[Update],
[original],[1.12],[1.08],[3.00],[1.08],[151.12],
[classic],[1.08],[1.08],[3.04],[1.08],[152.83],
[large],[1.08],[1.04],[3.17],[1.04],[168.33],
)
== Dense payloads
Each row contains 1500 payload bytes. Base is the original engine. The final line repeats the largest test with the default 16-page ceiling. Open time includes loading the root. Wide p50 and p95 in microseconds.
#table(columns:(1.4fr,1fr,1fr,1fr,1fr,1fr,),inset:3pt,
[Rows],[File MiB],[Open ms],[Reads],[Wide p50],[Wide p95],
[Base 3.6k],[6.27],[6.96],[3743],[3.04],[5.54],
[3,600],[6.24],[0.90],[9],[3.29],[5.96],
[90,000],[155.41],[0.94],[11],[6.00],[8.17],
[630,000],[1,087.60],[1.00],[11],[6.42],[9.58],
[1,260,000],[2,174.96],[0.92],[11],[6.75],[9.83],
[1,500,120],[2,589.09],[0.95],[11],[6.96],[10.38],
[16 pages],[2,589.09],[0.96],[11],[7.00],[10.42],
)
After the read workload. Native and Lua peaks in KiB. RSS in MiB. Recent and repeat p50 in microseconds.
#table(columns:(1.4fr,1fr,1fr,1fr,1fr,1fr,),inset:3pt,
[Rows],[Native],[Lua],[RSS],[Recent],[Repeat],
[Base 3.6k],[1,112.80],[574.18],[7.27],[2.71],[2.83],
[3,600],[1,114.05],[574.53],[7.28],[1.08],[1.04],
[90,000],[1,114.05],[574.53],[7.30],[1.08],[1.08],
[630,000],[1,114.05],[574.53],[7.30],[1.08],[1.08],
[1,260,000],[1,114.05],[574.54],[7.23],[1.08],[1.08],
[1,500,120],[1,114.05],[574.54],[7.25],[1.12],[1.12],
[16 pages],[118.42],[574.53],[6.08],[3.08],[3.04],
)
