#import "../../docs/style.typ": *
#show: template.with("Matched CRUD",version:"LPS3 / v3")
#set table(inset:3.5pt,stroke:(bottom:0.4pt + rgb("#c8d8d8")),fill:(_,y)=>if y==0 {rgb("#eaf5f2")})
#show table: set text(size:9pt)
= 100,000 messages
#note[Contract v3 · 2026-12-29 · Apple M4 Max · 705dbb64e5]
Times are per whole group. Each percentile is the median of that percentile across trials. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Mbed TLS and OpenSSL both use AES-256-GCM with LZ4. Mbed TLS is the ratio baseline. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*PTree + LZ4 + Mbed TLS*],[*3.15*],[*3.04*],[*9.85*],[*5.77*],[*7.83*],
[PTree + LZ4 + OpenSSL],[3.04],[2.96],[9.75],[6.04],[7.81],
[C SQLite],[5.17],[5.35],[8.62],[4.48],[6.67],
[Lua SQLite],[5.62],[5.79],[14.77],[5.02],[6.94],
[LP SQLite],[6.94],[7.15],[42.38],[11.98],[38.94],
[LP LMDB],[3.31],[3.25],[36.40],[7.04],[35.62],
[PTree],[2.88],[2.67],[9.62],[3.96],[7.69],
[PTree + LZ4],[3.98],[3.65],[9.73],[5.77],[7.79],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*PTree + LZ4 + Mbed TLS*],[*303.29*],[*239.79*],[*1,259.69*],[*624.21*],
[PTree + LZ4 + OpenSSL],[292.35],[222.37],[1,251.38],[613.98],
[C SQLite],[541.42],[110.94],[4,667.06],[402.10],
[Lua SQLite],[552.12],[149.69],[4,677.94],[787.71],
[LP SQLite],[753.29],[219.54],[6,114.33],[1,157.56],
[LP LMDB],[313.58],[149.48],[3,008.15],[1,359.06],
[PTree],[258.31],[191.17],[1,227.29],[576.33],
[PTree + LZ4],[344.48],[274.54],[1,250.40],[595.69],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*PTree + LZ4 + Mbed TLS*],[*190.19*],[*249.71*],[*1,295.29*],[*19,836.21*],[*10,811.04*],
[PTree + LZ4 + OpenSSL],[186.10],[273.85],[1,387.17],[19,625.81],[10,795.40],
[C SQLite],[224.33],[248.85],[1,296.71],[23,006.62],[11,589.23],
[Lua SQLite],[221.75],[254.46],[1,202.62],[23,005.17],[12,394.98],
[LP SQLite],[275.77],[523.12],[2,417.15],[27,433.71],[21,996.77],
[LP LMDB],[180.23],[356.23],[1,358.15],[18,060.12],[12,435.46],
[PTree],[156.50],[213.69],[1,196.19],[14,862.65],[8,632.54],
[PTree + LZ4],[229.21],[314.96],[1,584.44],[20,724.27],[12,383.29],)

#pagebreak()
= 100,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*PTree + LZ4 + Mbed TLS*],[*171.75*],[*276.85*],[*1,329.94*],[*16,979.62*],[*10,655.17*],
[PTree + LZ4 + OpenSSL],[165.44],[278.90],[1,398.12],[16,744.67],[10,571.71],
[C SQLite],[197.83],[221.98],[982.48],[21,765.79],[8,840.19],
[Lua SQLite],[195.35],[214.94],[977.88],[21,295.60],[8,823.17],
[LP SQLite],[248.58],[421.40],[1,945.40],[24,942.23],[16,031.06],
[LP LMDB],[142.06],[280.40],[1,328.63],[14,611.44],[11,120.77],
[PTree],[144.94],[234.06],[1,202.25],[13,528.38],[9,690.60],
[PTree + LZ4],[178.77],[303.67],[1,631.48],[17,375.29],[11,858.71],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*PTree + LZ4 + Mbed TLS*],[*210.40*],[*281.52*],[*1,312.75*],[*19,403.00*],[*10,003.54*],
[PTree + LZ4 + OpenSSL],[208.94],[272.71],[1,264.94],[19,207.27],[10,359.44],
[C SQLite],[222.27],[269.10],[1,172.21],[23,189.92],[12,259.81],
[Lua SQLite],[216.54],[260.46],[1,199.42],[23,811.71],[11,725.33],
[LP SQLite],[272.13],[477.12],[2,106.62],[26,972.00],[17,990.79],
[LP LMDB],[210.58],[353.33],[1,431.96],[18,014.21],[11,524.27],
[PTree],[158.90],[253.90],[1,265.73],[17,270.60],[10,192.88],
[PTree + LZ4],[211.00],[301.25],[1,624.12],[20,401.02],[11,537.48],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*PTree + LZ4 + Mbed TLS*],[*3.04*],[*3.96*],[*7.35*],[*56.17*],
[PTree + LZ4 + OpenSSL],[2.96],[3.75],[6.83],[197.54],
[C SQLite],[5.35],[6.46],[7.71],[104.67],
[Lua SQLite],[5.79],[7.08],[9.15],[41.08],
[LP SQLite],[7.15],[8.73],[12.60],[75.29],
[LP LMDB],[3.25],[4.35],[9.79],[48.75],
[PTree],[2.67],[3.33],[6.25],[45.58],
[PTree + LZ4],[3.65],[4.52],[6.96],[125.79],)

== Random batches of 100, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*PTree + LZ4 + Mbed TLS*],[*239.79*],[*301.62*],[*320.46*],[*340.67*],
[PTree + LZ4 + OpenSSL],[222.37],[285.27],[318.90],[336.42],
[C SQLite],[110.94],[124.88],[139.15],[172.29],
[Lua SQLite],[149.69],[161.77],[172.25],[192.88],
[LP SQLite],[219.54],[297.31],[308.73],[367.12],
[LP LMDB],[149.48],[224.35],[244.23],[268.50],
[PTree],[191.17],[253.19],[277.69],[344.83],
[PTree + LZ4],[274.54],[341.29],[361.17],[411.75],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*PTree + LZ4 + Mbed TLS*],[*7.52*],[*1,060.92*],[*–*],[*239.85*],[*6.48*],
[PTree + LZ4 + OpenSSL],[7.58],[1,165.35],[–],[239.25],[6.48],
[C SQLite],[3.37],[–],[186.86],[–],[14.75],
[Lua SQLite],[4.83],[179.59],[186.86],[–],[14.75],
[LP SQLite],[6.48],[1,116.38],[159.70],[–],[21.64],
[LP LMDB],[36.91],[1,088.11],[–],[–],[33.64],
[PTree],[5.48],[1,170.53],[–],[158.48],[21.45],
[PTree + LZ4],[5.59],[1,133.24],[–],[175.14],[7.70],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= 10,000 messages
#note[Contract v3 · 2026-12-29 · Apple M4 Max · 705dbb64e5]
Times are per whole group. Each percentile is the median of that percentile across trials. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Mbed TLS and OpenSSL both use AES-256-GCM with LZ4. Mbed TLS is the ratio baseline. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*PTree + LZ4 + Mbed TLS*],[*2.75*],[*2.83*],[*9.67*],[*2.52*],[*7.67*],
[PTree + LZ4 + OpenSSL],[2.71],[2.77],[9.67],[2.50],[7.79],
[C SQLite],[5.08],[5.00],[8.23],[4.81],[6.35],
[Lua SQLite],[5.46],[5.65],[14.62],[5.21],[7.06],
[LP SQLite],[6.71],[6.94],[41.83],[12.31],[38.44],
[LP LMDB],[2.54],[2.90],[35.40],[6.58],[34.50],
[PTree],[1.81],[1.88],[9.25],[3.48],[7.23],
[PTree + LZ4],[2.38],[2.33],[9.23],[4.38],[7.29],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*PTree + LZ4 + Mbed TLS*],[*268.79*],[*208.56*],[*1,244.62*],[*612.25*],
[PTree + LZ4 + OpenSSL],[262.79],[200.06],[1,251.48],[606.58],
[C SQLite],[506.83],[81.69],[4,672.17],[387.06],
[Lua SQLite],[548.96],[123.48],[4,930.85],[766.00],
[LP SQLite],[685.00],[171.52],[6,148.69],[1,117.15],
[LP LMDB],[281.10],[125.62],[2,962.92],[1,318.12],
[PTree],[181.65],[121.46],[1,226.33],[583.44],
[PTree + LZ4],[225.85],[166.38],[1,228.56],[599.77],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*PTree + LZ4 + Mbed TLS*],[*183.71*],[*205.23*],[*1,011.67*],[*16,511.92*],[*8,573.58*],
[PTree + LZ4 + OpenSSL],[181.98],[201.79],[1,029.58],[16,444.81],[8,637.19],
[C SQLite],[214.35],[263.37],[1,123.04],[24,153.69],[11,209.71],
[Lua SQLite],[216.50],[263.31],[1,162.75],[23,420.04],[12,821.67],
[LP SQLite],[274.06],[433.54],[2,008.90],[27,527.21],[18,683.92],
[LP LMDB],[133.87],[247.15],[1,043.58],[14,812.44],[10,321.25],
[PTree],[137.08],[190.38],[945.63],[14,462.19],[8,196.77],
[PTree + LZ4],[179.77],[226.44],[1,188.81],[17,473.85],[8,409.67],)

#pagebreak()
= 10,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*PTree + LZ4 + Mbed TLS*],[*160.52*],[*213.31*],[*1,050.25*],[*14,287.00*],[*8,670.58*],
[PTree + LZ4 + OpenSSL],[159.46],[214.90],[1,108.77],[14,763.54],[8,677.38],
[C SQLite],[197.35],[210.90],[979.44],[20,317.08],[10,509.00],
[Lua SQLite],[204.58],[210.96],[997.81],[20,449.58],[9,512.06],
[LP SQLite],[233.81],[365.15],[1,751.50],[24,751.08],[15,584.44],
[LP LMDB],[122.21],[224.90],[1,068.25],[11,895.96],[9,913.31],
[PTree],[125.12],[194.15],[977.29],[12,701.17],[8,795.83],
[PTree + LZ4],[139.62],[206.60],[1,135.75],[13,810.29],[8,582.33],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*PTree + LZ4 + Mbed TLS*],[*167.29*],[*212.00*],[*1,068.83*],[*15,902.48*],[*7,938.52*],
[PTree + LZ4 + OpenSSL],[167.00],[215.92],[1,089.50],[15,895.40],[7,925.52],
[C SQLite],[216.31],[265.71],[1,116.17],[22,769.42],[11,138.60],
[Lua SQLite],[220.75],[268.73],[1,177.83],[23,498.73],[11,390.85],
[LP SQLite],[256.58],[394.58],[1,815.35],[27,882.92],[16,763.85],
[LP LMDB],[162.44],[248.75],[1,040.35],[14,087.42],[9,117.62],
[PTree],[145.19],[208.58],[1,100.21],[15,887.25],[9,532.48],
[PTree + LZ4],[165.79],[217.71],[1,291.77],[17,006.58],[9,510.46],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*PTree + LZ4 + Mbed TLS*],[*2.83*],[*3.19*],[*6.67*],[*41.71*],
[PTree + LZ4 + OpenSSL],[2.77],[3.19],[6.23],[44.92],
[C SQLite],[5.00],[5.98],[6.79],[83.42],
[Lua SQLite],[5.65],[6.75],[9.46],[142.17],
[LP SQLite],[6.94],[8.19],[11.35],[99.67],
[LP LMDB],[2.90],[3.65],[9.27],[46.00],
[PTree],[1.88],[2.12],[5.62],[40.12],
[PTree + LZ4],[2.33],[2.69],[6.10],[51.92],)

== Random batches of 100, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*PTree + LZ4 + Mbed TLS*],[*208.56*],[*268.71*],[*281.48*],[*314.88*],
[PTree + LZ4 + OpenSSL],[200.06],[260.65],[274.83],[283.54],
[C SQLite],[81.69],[86.94],[92.15],[105.79],
[Lua SQLite],[123.48],[132.65],[139.44],[173.71],
[LP SQLite],[171.52],[252.25],[266.92],[293.04],
[LP LMDB],[125.62],[205.69],[221.50],[231.08],
[PTree],[121.46],[179.96],[205.19],[211.54],
[PTree + LZ4],[166.38],[232.73],[238.88],[291.38],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*PTree + LZ4 + Mbed TLS*],[*7.45*],[*1,150.56*],[*–*],[*227.78*],[*0.70*],
[PTree + LZ4 + OpenSSL],[7.53],[1,175.85],[–],[227.18],[0.70],
[C SQLite],[3.33],[–],[186.86],[–],[1.40],
[Lua SQLite],[4.63],[179.61],[186.86],[–],[1.40],
[LP SQLite],[6.41],[1,109.82],[156.19],[–],[1.97],
[LP LMDB],[7.61],[1,072.01],[–],[–],[3.53],
[PTree],[5.34],[1,143.83],[–],[154.46],[2.12],
[PTree + LZ4],[5.36],[1,055.52],[–],[171.12],[0.74],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= Relative latency and throughput
Ratios divide the row’s median latency by encrypted native LuaPersist for the same operation. Below 1.00 means less time. Random throughput includes slow reads across the complete 4,000-get sequence.
== 100,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*PTree + LZ4 + Mbed TLS*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*302,920*],
[PTree + LZ4 + OpenSSL],[0.97],[0.99],[0.96],[0.93],[312,020],
[C SQLite],[1.64],[0.88],[1.79],[0.46],[184,899],
[Lua SQLite],[1.79],[1.50],[1.82],[0.62],[169,672],
[LP SQLite],[2.21],[4.30],[2.48],[0.92],[136,585],
[LP LMDB],[1.05],[3.69],[1.03],[0.62],[281,898],
[PTree],[0.91],[0.98],[0.85],[0.80],[361,408],
[PTree + LZ4],[1.27],[0.99],[1.14],[1.14],[278,460],)

== 10,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*PTree + LZ4 + Mbed TLS*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*345,542*],
[PTree + LZ4 + OpenSSL],[0.98],[1.00],[0.98],[0.96],[352,845],
[C SQLite],[1.85],[0.85],[1.89],[0.39],[198,442],
[Lua SQLite],[1.98],[1.51],[2.04],[0.59],[175,963],
[LP SQLite],[2.44],[4.33],[2.55],[0.82],[139,237],
[LP LMDB],[0.92],[3.66],[1.05],[0.60],[323,874],
[PTree],[0.66],[0.96],[0.68],[0.58],[497,956],
[PTree + LZ4],[0.86],[0.95],[0.84],[0.80],[405,732],)

== Additional measurements
The summary JSON records minimum and maximum whole-phase times, component peaks and counts per second. Native bytes issued include metadata and journal activity. SQL and LMDB write measurements are unavailable on this host path. Absolute file size measures logical extent after deletion.
Run the independent SDK lifecycle workload to examine forced collection, observation, authorization, bounded compaction and cache purges. Those timings are outside the eight-engine contract.
#pagebreak()
= Reading these results
The full run rotates all eight engines through eight positions at each size. Quick and scale are single-round checks. Fresh processes use private stores and disposable encryption keys. Each phase of the CRUD extension closes and reopens the store for verification outside the timed interval.
Latest 20 measures descending retrieval. Write groups touch new test records. Updates change the read flag. Deletes remove the same IDs. A random-100 batch uses one read transaction. The 1,000-row batch uses four groups of 250.
A one-sample bulk phase cannot estimate a tail. The raw CSV includes counts, per-process percentiles, elapsed times and measured native writes. The summary adds groups per second. Garbage collector pauses and cross-provider write amplification are unavailable in this contract. See benchmarks/specification.typ for detailed limitations.
#raw("{\n  \"mode\": \"full\",\n  \"revision\": \"705dbb64e5e88fe8e64a8503c2ca29c33fc5a955\",\n  \"os\": \"macOS-26.6.2-arm64-arm-64bit-Mach-O\",\n  \"cpu\": \"Apple M4 Max\",\n  \"libraries\": {\n    \"lua\": \"5.5.1\",\n    \"sqlite3\": \"3.55.0\",\n    \"libzstd\": \"1.6.0\",\n    \"openssl\": \"3.5.10\"\n  },\n  \"compiler\": \"Apple clang version 21.0.0 (clang-2100.4.1.1)\",\n  \"utc\": \"2026-12-29T07:40:32.316687+00:00\",\n  \"sha256\": \"07a132be0f5a5eda4ecd958fea8561259309f4c89c1a9cf752557a92beff82d3\"\n}",block:true)
