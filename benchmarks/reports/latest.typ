#import "../../docs/style.typ": *
#show: template.with("Matched CRUD",version:"LPS3 / v2")
#set table(inset:3.5pt,stroke:(bottom:0.4pt + rgb("#c8d8d8")),fill:(_,y)=>if y==0 {rgb("#eaf5f2")})
#show table: set text(size:9pt)
= 100,000 messages
#note[Contract v2 · 2026-12-26 · Apple M4 Max · ae2474526a]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*3.67*],[*3.42*],[*9.79*],[*5.67*],[*7.75*],
[C SQLite],[5.88],[5.58],[8.71],[5.21],[7.08],
[Lua SQLite],[6.38],[5.88],[14.96],[5.58],[7.50],
[LP SQLite],[7.92],[7.67],[45.00],[12.00],[41.54],
[LP LMDB],[3.83],[3.42],[38.62],[7.04],[37.75],
[LP Native],[3.21],[3.00],[9.83],[4.25],[7.67],
[LP LZ4],[4.21],[4.00],[9.50],[6.17],[7.46],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*401.96*],[*382.58*],[*1,300.00*],[*1,161.42*],
[C SQLite],[557.00],[106.33],[4,642.12],[407.12],
[Lua SQLite],[589.00],[149.33],[5,127.83],[777.88],
[LP SQLite],[755.79],[240.83],[6,361.17],[1,358.04],
[LP LMDB],[324.38],[162.75],[3,133.96],[1,518.04],
[LP Native],[286.21],[265.50],[1,271.12],[1,131.21],
[LP LZ4],[361.92],[344.46],[1,294.58],[1,141.12],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*210.12*],[*313.17*],[*1,662.75*],[*20,563.46*],[*13,978.96*],
[C SQLite],[228.00],[277.58],[1,149.08],[25,041.42],[11,991.42],
[Lua SQLite],[227.79],[255.00],[1,234.71],[23,317.58],[11,717.71],
[LP SQLite],[325.92],[525.42],[2,345.71],[28,737.21],[22,925.12],
[LP LMDB],[185.83],[275.75],[1,243.92],[19,192.04],[12,199.92],
[LP Native],[165.50],[265.33],[1,445.08],[17,949.71],[11,730.21],
[LP LZ4],[232.67],[321.83],[1,728.71],[20,423.46],[14,555.83],)

#pagebreak()
= 100,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*178.29*],[*369.38*],[*1,693.00*],[*18,316.04*],[*14,151.50*],
[C SQLite],[191.75],[204.33],[930.92],[20,647.21],[8,758.67],
[Lua SQLite],[204.83],[216.12],[992.38],[21,148.83],[8,726.58],
[LP SQLite],[271.50],[496.62],[1,994.88],[27,404.38],[17,999.12],
[LP LMDB],[153.38],[303.71],[1,417.96],[15,679.04],[13,750.00],
[LP Native],[150.46],[319.71],[1,557.25],[15,473.75],[13,646.04],
[LP LZ4],[175.54],[367.58],[2,002.62],[16,789.50],[14,937.21],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*231.58*],[*310.83*],[*1,506.71*],[*20,268.08*],[*12,416.71*],
[C SQLite],[224.17],[257.83],[1,167.04],[24,458.29],[11,543.00],
[Lua SQLite],[242.79],[270.12],[1,135.25],[22,814.42],[12,330.33],
[LP SQLite],[320.21],[454.79],[2,215.29],[27,666.33],[18,085.46],
[LP LMDB],[213.75],[354.33],[1,263.21],[18,737.42],[12,290.75],
[LP Native],[168.54],[296.33],[1,532.04],[20,208.21],[13,106.17],
[LP LZ4],[196.67],[316.08],[1,728.71],[21,013.00],[12,759.71],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*3.42*],[*6.71*],[*8.83*],[*172.75*],
[C SQLite],[5.58],[6.50],[7.08],[74.58],
[Lua SQLite],[5.88],[7.46],[9.92],[69.25],
[LP SQLite],[7.67],[9.33],[12.96],[137.38],
[LP LMDB],[3.42],[4.50],[10.00],[46.96],
[LP Native],[3.00],[3.67],[7.50],[473.54],
[LP LZ4],[4.00],[4.58],[7.54],[1,189.50],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.34*],[*1,021.65*],[*–*],[*239.05*],[*6.48*],
[C SQLite],[3.39],[–],[186.86],[–],[14.75],
[Lua SQLite],[4.78],[177.06],[186.86],[–],[14.75],
[LP SQLite],[6.48],[1,068.98],[159.70],[–],[21.64],
[LP LMDB],[36.64],[990.03],[–],[–],[33.64],
[LP Native],[5.19],[1,067.79],[–],[158.11],[21.45],
[LP LZ4],[5.33],[1,069.21],[–],[174.76],[7.70],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= 10,000 messages
#note[Contract v2 · 2026-12-26 · Apple M4 Max · ae2474526a]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*2.88*],[*2.96*],[*9.33*],[*2.42*],[*7.50*],
[C SQLite],[4.67],[4.62],[7.50],[4.25],[5.79],
[Lua SQLite],[5.00],[5.04],[14.17],[4.83],[6.67],
[LP SQLite],[6.50],[6.50],[42.17],[10.71],[39.08],
[LP LMDB],[3.08],[2.79],[36.58],[6.25],[36.00],
[LP Native],[1.88],[1.96],[9.00],[3.38],[7.04],
[LP LZ4],[2.29],[2.42],[8.96],[4.29],[6.96],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*280.00*],[*258.62*],[*1,249.25*],[*1,110.38*],
[C SQLite],[473.42],[80.12],[3,971.58],[373.67],
[Lua SQLite],[515.38],[119.83],[4,618.54],[756.96],
[LP SQLite],[654.75],[183.71],[5,639.96],[1,287.88],
[LP LMDB],[277.50],[137.46],[2,764.92],[1,478.46],
[LP Native],[190.29],[170.42],[1,233.83],[1,083.50],
[LP LZ4],[232.38],[217.58],[1,233.04],[1,067.50],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*201.00*],[*264.75*],[*1,200.00*],[*17,955.71*],[*10,864.12*],
[C SQLite],[221.38],[272.04],[1,125.75],[22,837.92],[11,356.58],
[Lua SQLite],[215.58],[271.38],[1,227.08],[22,928.62],[13,653.88],
[LP SQLite],[269.33],[424.58],[1,945.38],[28,266.38],[18,168.79],
[LP LMDB],[129.71],[228.62],[974.12],[13,705.71],[9,544.75],
[LP Native],[137.38],[245.54],[1,092.92],[14,450.21],[10,218.46],
[LP LZ4],[169.42],[265.71],[1,304.17],[17,004.71],[10,431.25],)

#pagebreak()
= 10,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*170.54*],[*283.25*],[*1,472.17*],[*16,636.71*],[*12,232.46*],
[C SQLite],[202.71],[202.46],[993.92],[20,180.46],[9,620.12],
[Lua SQLite],[205.83],[209.75],[1,055.62],[21,013.33],[8,991.17],
[LP SQLite],[232.42],[418.46],[1,838.67],[23,706.42],[16,541.79],
[LP LMDB],[117.54],[265.62],[1,298.96],[11,579.00],[11,638.58],
[LP Native],[127.04],[261.04],[1,370.96],[13,015.08],[12,650.38],
[LP LZ4],[132.25],[273.83],[1,458.00],[13,243.25],[12,178.96],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*184.25*],[*260.04*],[*1,242.58*],[*18,733.46*],[*9,848.17*],
[C SQLite],[215.29],[268.25],[1,105.46],[23,417.88],[11,294.12],
[Lua SQLite],[222.92],[269.54],[1,128.04],[23,077.21],[10,609.08],
[LP SQLite],[262.54],[367.92],[1,707.42],[27,556.25],[15,667.67],
[LP LMDB],[147.83],[214.92],[997.04],[13,508.67],[8,983.92],
[LP Native],[143.96],[238.92],[1,289.71],[15,443.54],[11,383.62],
[LP LZ4],[167.04],[256.21],[1,396.71],[17,299.29],[11,215.79],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*2.96*],[*3.38*],[*6.21*],[*76.04*],
[C SQLite],[4.62],[5.54],[6.17],[29.38],
[Lua SQLite],[5.04],[6.33],[8.21],[22.42],
[LP SQLite],[6.50],[7.88],[10.46],[50.38],
[LP LMDB],[2.79],[3.50],[9.46],[63.42],
[LP Native],[1.96],[2.29],[5.04],[90.00],
[LP LZ4],[2.42],[2.71],[5.38],[45.25],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.23*],[*1,032.34*],[*–*],[*226.98*],[*0.70*],
[C SQLite],[3.28],[–],[186.86],[–],[1.40],
[Lua SQLite],[4.70],[198.55],[186.86],[–],[1.40],
[LP SQLite],[6.38],[1,068.47],[156.19],[–],[1.97],
[LP LMDB],[7.44],[1,034.45],[–],[–],[3.53],
[LP Native],[5.05],[1,042.65],[–],[154.09],[2.12],
[LP LZ4],[5.11],[1,062.25],[–],[170.73],[0.74],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= Relative latency and throughput
Ratios divide the row’s median latency by encrypted native LuaPersist for the same operation. Below 1.00 means less time. Random throughput includes slow reads across the complete 4,000-get sequence.
== 100,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + AES*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*235,407*],
[C SQLite],[1.60],[0.89],[1.39],[0.28],[178,106],
[Lua SQLite],[1.74],[1.53],[1.47],[0.39],[163,754],
[LP SQLite],[2.16],[4.60],[1.88],[0.63],[126,495],
[LP LMDB],[1.05],[3.94],[0.81],[0.43],[272,554],
[LP Native],[0.88],[1.00],[0.71],[0.69],[319,788],
[LP LZ4],[1.15],[0.97],[0.90],[0.90],[261,089],)

== 10,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + AES*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*333,643*],
[C SQLite],[1.62],[0.80],[1.69],[0.31],[218,234],
[Lua SQLite],[1.74],[1.52],[1.84],[0.46],[193,186],
[LP SQLite],[2.26],[4.52],[2.34],[0.71],[148,492],
[LP LMDB],[1.07],[3.92],[0.99],[0.53],[333,454],
[LP Native],[0.65],[0.96],[0.68],[0.66],[474,964],
[LP LZ4],[0.80],[0.96],[0.83],[0.84],[395,587],)

== Additional measurements
The summary JSON records minimum and maximum whole-phase times, component peaks and counts per second. Native bytes issued include metadata and journal activity. SQL and LMDB write measurements are unavailable on this host path. Absolute file size measures logical extent after deletion.
Run the independent SDK lifecycle workload to examine forced collection, observation, authorization, bounded compaction and cache purges. Those timings are outside the seven-engine contract.
#pagebreak()
= Reading these results
The full run rotates all seven engines through seven positions at each size. Quick and scale are single-round checks. Fresh processes use private stores and disposable encryption keys. Each phase of the CRUD extension closes and reopens the store for verification outside the timed interval.
Latest 20 measures descending retrieval. Write groups touch new test records. Updates change the read flag. Deletes remove the same IDs. A random-100 batch uses one read transaction. The 1,000-row batch uses four groups of 250.
A one-sample bulk phase cannot estimate a tail. The raw CSV includes counts, per-process percentiles, elapsed times and measured native writes. The summary adds groups per second. Garbage collector pauses and cross-provider write amplification are unavailable in this contract. See benchmarks/specification.typ for detailed limitations.
#raw("{\n  \"mode\": \"full\",\n  \"revision\": \"ae2474526ac10f956d251558c637e8b38375f6be\",\n  \"os\": \"macOS-26.6.2-arm64-arm-64bit-Mach-O\",\n  \"cpu\": \"Apple M4 Max\",\n  \"libraries\": {\n    \"lua\": \"5.5.1\",\n    \"sqlite3\": \"3.55.0\",\n    \"libzstd\": \"1.6.0\",\n    \"openssl\": \"3.5.10\"\n  },\n  \"compiler\": \"Apple clang version 21.0.0 (clang-2100.4.1.1)\",\n  \"utc\": \"2026-12-26T19:03:54.331536+00:00\",\n  \"sha256\": \"27e52f684960b412c1614ac1ddf28d2b28fa91f1a0daba0f2754fead69f583d1\"\n}",block:true)
