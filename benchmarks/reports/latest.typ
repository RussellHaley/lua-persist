#import "../../docs/style.typ": *
#show: template.with("Matched CRUD",version:"LPS3 / v2")
#set table(inset:3.5pt,stroke:(bottom:0.4pt + rgb("#c8d8d8")),fill:(_,y)=>if y==0 {rgb("#eaf5f2")})
#show table: set text(size:9pt)
= 100,000 messages
#note[Contract v2 · 2026-12-27 · Apple M4 Max · c9e7951a67]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*3.50*],[*3.29*],[*9.71*],[*6.96*],[*7.71*],
[C SQLite],[6.21],[5.88],[9.21],[5.54],[7.29],
[Lua SQLite],[6.46],[6.46],[15.12],[5.50],[8.04],
[LP SQLite],[8.54],[8.00],[46.00],[12.42],[42.46],
[LP LMDB],[4.21],[3.58],[38.88],[7.33],[38.00],
[LP Native],[3.21],[3.00],[9.75],[4.21],[7.62],
[LP LZ4],[4.29],[4.08],[9.71],[6.29],[7.62],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*333.71*],[*300.96*],[*1,309.42*],[*1,110.50*],
[C SQLite],[576.88],[112.67],[4,883.25],[422.50],
[Lua SQLite],[632.75],[155.71],[5,511.00],[813.50],
[LP SQLite],[821.71],[248.08],[6,713.17],[1,335.79],
[LP LMDB],[340.17],[185.58],[3,215.88],[1,543.96],
[LP Native],[288.96],[265.25],[1,263.42],[1,086.88],
[LP LZ4],[364.38],[342.21],[1,314.83],[1,124.38],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*216.38*],[*314.04*],[*1,588.79*],[*22,158.58*],[*13,292.46*],
[C SQLite],[236.96],[293.62],[1,359.12],[25,757.71],[13,307.25],
[Lua SQLite],[227.79],[273.71],[1,312.29],[25,304.08],[12,662.88],
[LP SQLite],[293.75],[513.54],[2,590.29],[30,559.12],[24,064.83],
[LP LMDB],[203.58],[292.92],[1,348.71],[20,213.29],[12,024.46],
[LP Native],[157.96],[231.79],[1,261.33],[15,810.25],[10,543.25],
[LP LZ4],[221.25],[313.17],[1,572.42],[20,101.92],[13,999.96],)

#pagebreak()
= 100,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*185.79*],[*339.88*],[*1,735.83*],[*19,102.58*],[*14,567.42*],
[C SQLite],[234.42],[242.58],[1,052.79],[21,165.33],[9,854.46],
[Lua SQLite],[220.42],[230.75],[962.08],[23,679.75],[9,506.33],
[LP SQLite],[270.79],[455.67],[2,211.21],[27,426.17],[18,655.92],
[LP LMDB],[164.29],[302.79],[1,512.54],[16,261.79],[13,955.83],
[LP Native],[143.00],[298.08],[1,510.33],[14,077.83],[13,057.88],
[LP LZ4],[171.33],[344.00],[1,909.75],[17,184.88],[14,820.42],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*230.79*],[*322.42*],[*1,568.88*],[*21,425.38*],[*12,313.67*],
[C SQLite],[235.92],[279.46],[1,373.38],[24,147.58],[12,086.92],
[Lua SQLite],[236.08],[265.00],[1,251.08],[25,216.38],[12,350.58],
[LP SQLite],[290.79],[499.38],[2,196.25],[28,398.38],[18,761.96],
[LP LMDB],[216.25],[274.00],[1,162.83],[19,406.29],[11,371.58],
[LP Native],[158.62],[263.50],[1,396.38],[17,808.67],[11,587.71],
[LP LZ4],[200.54],[282.04],[1,565.08],[20,523.83],[12,125.96],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*3.29*],[*4.21*],[*7.75*],[*47.17*],
[C SQLite],[5.88],[9.33],[11.04],[55.58],
[Lua SQLite],[6.46],[10.96],[14.12],[83.29],
[LP SQLite],[8.00],[11.00],[15.50],[83.17],
[LP LMDB],[3.58],[4.62],[11.00],[44.83],
[LP Native],[3.00],[3.75],[7.21],[84.04],
[LP LZ4],[4.08],[4.83],[7.54],[45.29],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.30*],[*1,081.08*],[*–*],[*239.05*],[*6.48*],
[C SQLite],[3.39],[–],[186.86],[–],[14.75],
[Lua SQLite],[4.78],[186.63],[186.86],[–],[14.75],
[LP SQLite],[6.23],[795.91],[159.70],[–],[21.64],
[LP LMDB],[36.77],[963.52],[–],[–],[33.64],
[LP Native],[5.19],[1,080.41],[–],[158.11],[21.45],
[LP LZ4],[5.36],[1,056.96],[–],[174.76],[7.70],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= 10,000 messages
#note[Contract v2 · 2026-12-27 · Apple M4 Max · c9e7951a67]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*3.12*],[*3.08*],[*9.62*],[*2.46*],[*7.67*],
[C SQLite],[5.21],[5.29],[8.33],[4.96],[6.50],
[Lua SQLite],[6.00],[5.92],[14.88],[5.71],[7.29],
[LP SQLite],[7.71],[7.38],[43.88],[12.04],[40.83],
[LP LMDB],[3.50],[3.17],[37.58],[6.83],[36.75],
[LP Native],[2.00],[2.00],[9.21],[3.71],[7.08],
[LP LZ4],[2.46],[2.50],[9.29],[4.54],[7.12],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*294.46*],[*269.96*],[*1,274.88*],[*1,096.67*],
[C SQLite],[541.88],[84.29],[4,868.08],[393.46],
[Lua SQLite],[593.96],[124.96],[5,397.25],[780.83],
[LP SQLite],[752.33],[193.96],[6,696.62],[1,309.54],
[LP LMDB],[308.67],[148.96],[3,157.62],[1,492.00],
[LP Native],[195.62],[175.75],[1,254.29],[1,073.71],
[LP LZ4],[245.25],[223.79],[1,273.50],[1,085.08],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*209.62*],[*270.96*],[*1,286.29*],[*18,860.46*],[*10,977.46*],
[C SQLite],[232.21],[258.46],[1,270.54],[25,462.17],[13,168.88],
[Lua SQLite],[236.00],[274.38],[1,289.25],[25,424.04],[13,820.25],
[LP SQLite],[294.04],[482.92],[2,212.75],[28,788.21],[21,956.96],
[LP LMDB],[149.75],[221.25],[986.92],[15,366.17],[10,337.50],
[LP Native],[145.29],[247.96],[1,087.12],[15,290.17],[10,479.71],
[LP LZ4],[177.58],[264.29],[1,280.50],[17,382.42],[10,588.75],)

#pagebreak()
= 10,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*183.83*],[*293.04*],[*1,471.67*],[*16,558.92*],[*12,473.21*],
[C SQLite],[214.42],[205.29],[1,021.71],[21,629.71],[10,912.38],
[Lua SQLite],[232.42],[205.88],[1,225.79],[23,095.12],[9,365.96],
[LP SQLite],[260.00],[443.96],[2,123.79],[27,415.46],[18,018.08],
[LP LMDB],[129.79],[270.21],[1,324.12],[13,583.88],[13,040.00],
[LP Native],[136.08],[270.54],[1,423.62],[14,167.21],[13,097.71],
[LP LZ4],[141.17],[281.96],[1,588.92],[13,979.25],[12,911.00],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*192.04*],[*268.46*],[*1,278.92*],[*18,759.17*],[*9,614.29*],
[C SQLite],[239.33],[289.42],[1,252.38],[23,443.46],[12,393.71],
[Lua SQLite],[220.12],[291.21],[1,439.71],[23,209.58],[12,036.58],
[LP SQLite],[292.42],[432.79],[1,911.75],[30,135.83],[17,751.17],
[LP LMDB],[161.62],[209.21],[929.92],[15,359.33],[9,723.79],
[LP Native],[151.33],[238.08],[1,291.71],[17,139.25],[11,294.58],
[LP LZ4],[163.33],[244.50],[1,487.92],[17,964.96],[11,475.83],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*3.08*],[*3.38*],[*7.17*],[*50.00*],
[C SQLite],[5.29],[9.54],[11.21],[37.71],
[Lua SQLite],[5.92],[7.00],[12.71],[103.79],
[LP SQLite],[7.38],[10.92],[15.58],[72.00],
[LP LMDB],[3.17],[3.96],[10.46],[83.17],
[LP Native],[2.00],[2.33],[5.79],[45.17],
[LP LZ4],[2.50],[2.92],[6.50],[51.92],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.23*],[*1,082.78*],[*–*],[*226.98*],[*0.70*],
[C SQLite],[3.33],[–],[186.86],[–],[1.40],
[Lua SQLite],[4.70],[177.13],[186.86],[–],[1.40],
[LP SQLite],[6.52],[1,065.37],[156.19],[–],[1.97],
[LP LMDB],[7.52],[1,023.72],[–],[–],[3.53],
[LP Native],[5.16],[1,075.11],[–],[154.09],[2.12],
[LP LZ4],[5.14],[1,080.51],[–],[170.73],[0.74],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= Relative latency and throughput
Ratios divide the row’s median latency by encrypted native LuaPersist for the same operation. Below 1.00 means less time. Random throughput includes slow reads across the complete 4,000-get sequence.
== 100,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + AES*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*277,086*],
[C SQLite],[1.77],[0.95],[1.73],[0.37],[167,185],
[Lua SQLite],[1.85],[1.56],[1.90],[0.52],[146,974],
[LP SQLite],[2.44],[4.74],[2.46],[0.82],[119,174],
[LP LMDB],[1.20],[4.00],[1.02],[0.62],[256,182],
[LP Native],[0.92],[1.00],[0.87],[0.88],[321,656],
[LP LZ4],[1.23],[1.00],[1.09],[1.14],[255,216],)

== 10,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + AES*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*316,541*],
[C SQLite],[1.67],[0.87],[1.84],[0.31],[183,234],
[Lua SQLite],[1.92],[1.55],[2.02],[0.46],[166,436],
[LP SQLite],[2.47],[4.56],[2.56],[0.72],[128,426],
[LP LMDB],[1.12],[3.90],[1.05],[0.55],[295,815],
[LP Native],[0.64],[0.96],[0.66],[0.65],[456,997],
[LP LZ4],[0.79],[0.97],[0.83],[0.83],[375,351],)

== Additional measurements
The summary JSON records minimum and maximum whole-phase times, component peaks and counts per second. Native bytes issued include metadata and journal activity. SQL and LMDB write measurements are unavailable on this host path. Absolute file size measures logical extent after deletion.
Run the independent SDK lifecycle workload to examine forced collection, observation, authorization, bounded compaction and cache purges. Those timings are outside the seven-engine contract.
#pagebreak()
= Reading these results
The full run rotates all seven engines through seven positions at each size. Quick and scale are single-round checks. Fresh processes use private stores and disposable encryption keys. Each phase of the CRUD extension closes and reopens the store for verification outside the timed interval.
Latest 20 measures descending retrieval. Write groups touch new test records. Updates change the read flag. Deletes remove the same IDs. A random-100 batch uses one read transaction. The 1,000-row batch uses four groups of 250.
A one-sample bulk phase cannot estimate a tail. The raw CSV includes counts, per-process percentiles, elapsed times and measured native writes. The summary adds groups per second. Garbage collector pauses and cross-provider write amplification are unavailable in this contract. See benchmarks/specification.typ for detailed limitations.
#raw("{\n  \"mode\": \"full\",\n  \"revision\": \"c9e7951a67895e6caf082e1e063721ec8476a205\",\n  \"os\": \"macOS-26.6.2-arm64-arm-64bit-Mach-O\",\n  \"cpu\": \"Apple M4 Max\",\n  \"libraries\": {\n    \"lua\": \"5.5.1\",\n    \"sqlite3\": \"3.55.0\",\n    \"libzstd\": \"1.6.0\",\n    \"openssl\": \"3.5.10\"\n  },\n  \"compiler\": \"Apple clang version 21.0.0 (clang-2100.4.1.1)\",\n  \"utc\": \"2026-12-27T04:52:07.882931+00:00\",\n  \"sha256\": \"04633ff568ea1321fa63c45cea46a6cff59cea4fe9c0f7b0b74e2bd33312bc71\"\n}",block:true)
