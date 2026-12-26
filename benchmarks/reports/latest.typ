#import "../../docs/style.typ": *
#show: template.with("Matched CRUD",version:"LPS3 / v2")
#set table(inset:3.5pt,stroke:(bottom:0.4pt + rgb("#c8d8d8")),fill:(_,y)=>if y==0 {rgb("#eaf5f2")})
#show table: set text(size:9pt)
= 100,000 messages
#note[Contract v2 · 2026-12-26 · Apple M4 Max · 23d21e7186]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*3.58*],[*3.25*],[*9.54*],[*5.46*],[*7.62*],
[C SQLite],[5.46],[5.25],[8.33],[5.00],[6.50],
[Lua SQLite],[5.96],[5.71],[14.92],[5.58],[7.46],
[LP SQLite],[7.46],[7.46],[44.25],[11.75],[41.33],
[LP LMDB],[3.96],[3.33],[38.75],[7.00],[37.50],
[LP Native],[3.04],[2.83],[9.58],[3.96],[7.54],
[LP LZ4],[4.17],[3.88],[9.54],[5.88],[7.50],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*372.92*],[*352.58*],[*1,253.92*],[*1,096.46*],
[C SQLite],[526.38],[104.58],[4,543.71],[401.04],
[Lua SQLite],[567.75],[146.54],[4,829.29],[771.33],
[LP SQLite],[724.62],[236.92],[6,068.46],[1,312.08],
[LP LMDB],[314.83],[165.12],[3,049.04],[1,511.58],
[LP Native],[271.42],[253.42],[1,241.12],[1,114.83],
[LP LZ4],[349.00],[334.42],[1,255.62],[1,091.25],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*196.83*],[*324.58*],[*1,831.54*],[*20,525.75*],[*12,526.25*],
[C SQLite],[234.33],[265.96],[1,188.96],[23,980.33],[11,942.83],
[Lua SQLite],[208.54],[231.33],[1,250.21],[22,868.88],[11,653.88],
[LP SQLite],[282.88],[564.75],[2,323.33],[26,974.00],[20,612.08],
[LP LMDB],[188.54],[329.29],[1,456.12],[18,907.88],[12,643.33],
[LP Native],[149.46],[251.42],[1,278.88],[15,096.58],[10,579.00],
[LP LZ4],[211.83],[339.71],[1,653.33],[19,661.25],[13,948.04],)

#pagebreak()
= 100,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*185.21*],[*334.21*],[*1,706.67*],[*18,137.88*],[*14,060.92*],
[C SQLite],[196.71],[221.62],[994.62],[20,846.54],[8,964.17],
[Lua SQLite],[185.83],[199.00],[984.46],[19,054.17],[8,605.88],
[LP SQLite],[240.79],[455.04],[1,834.42],[24,616.08],[17,590.83],
[LP LMDB],[157.50],[403.33],[1,451.00],[16,375.46],[13,669.62],
[LP Native],[137.33],[304.96],[1,400.38],[13,720.04],[13,009.71],
[LP LZ4],[170.54],[355.88],[1,769.29],[16,384.46],[14,786.75],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*214.92*],[*330.42*],[*1,604.00*],[*20,314.96*],[*12,381.62*],
[C SQLite],[241.79],[261.21],[1,132.00],[23,722.33],[11,663.00],
[Lua SQLite],[209.71],[258.25],[1,117.42],[22,874.54],[11,211.71],
[LP SQLite],[263.96],[416.08],[2,157.62],[26,866.67],[16,907.67],
[LP LMDB],[213.04],[271.54],[1,362.62],[18,952.58],[11,419.92],
[LP Native],[157.04],[287.04],[1,320.38],[17,649.21],[11,298.21],
[LP LZ4],[200.71],[296.00],[1,613.79],[20,098.75],[12,593.79],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*3.25*],[*6.50*],[*8.00*],[*66.29*],
[C SQLite],[5.25],[7.58],[10.54],[94.92],
[Lua SQLite],[5.71],[8.75],[11.88],[112.29],
[LP SQLite],[7.46],[9.29],[13.04],[49.83],
[LP LMDB],[3.33],[4.62],[10.42],[72.92],
[LP Native],[2.83],[3.46],[5.96],[43.12],
[LP LZ4],[3.88],[4.54],[6.25],[60.21],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.23*],[*1,001.25*],[*–*],[*239.05*],[*6.48*],
[C SQLite],[3.38],[–],[186.61],[–],[14.75],
[Lua SQLite],[4.81],[177.02],[186.61],[–],[14.75],
[LP SQLite],[6.48],[1,058.41],[159.45],[–],[21.64],
[LP LMDB],[36.69],[1,013.29],[–],[–],[33.64],
[LP Native],[5.11],[1,013.77],[–],[158.11],[21.45],
[LP LZ4],[5.20],[1,016.54],[–],[174.76],[7.70],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= 10,000 messages
#note[Contract v2 · 2026-12-26 · Apple M4 Max · 23d21e7186]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*2.96*],[*2.96*],[*9.79*],[*2.42*],[*7.75*],
[C SQLite],[4.71],[4.88],[8.08],[4.71],[6.33],
[Lua SQLite],[5.50],[5.46],[14.58],[5.17],[7.12],
[LP SQLite],[6.92],[6.96],[42.54],[11.58],[39.58],
[LP LMDB],[3.25],[2.96],[37.08],[6.62],[36.04],
[LP Native],[1.96],[2.00],[9.00],[3.54],[7.12],
[LP LZ4],[2.46],[2.46],[9.21],[4.42],[7.17],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*283.67*],[*264.33*],[*1,281.21*],[*1,122.17*],
[C SQLite],[504.08],[81.00],[4,505.42],[381.12],
[Lua SQLite],[529.33],[120.04],[4,802.58],[756.71],
[LP SQLite],[690.33],[185.67],[6,095.04],[1,307.75],
[LP LMDB],[295.92],[140.96],[3,004.42],[1,496.92],
[LP Native],[190.08],[170.96],[1,239.00],[1,095.08],
[LP LZ4],[235.54],[217.46],[1,262.54],[1,060.25],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*206.29*],[*272.92*],[*1,265.50*],[*18,674.21*],[*11,002.12*],
[C SQLite],[213.38],[262.42],[1,089.83],[22,983.38],[11,126.71],
[Lua SQLite],[212.17],[248.58],[1,068.33],[23,999.38],[12,749.54],
[LP SQLite],[276.75],[426.04],[1,968.71],[28,647.29],[17,947.75],
[LP LMDB],[130.33],[230.71],[1,050.00],[15,071.17],[9,858.92],
[LP Native],[150.17],[246.42],[1,169.62],[14,985.62],[10,457.71],
[LP LZ4],[174.12],[267.96],[1,385.58],[17,162.00],[10,389.38],)

#pagebreak()
= 10,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*170.42*],[*296.96*],[*1,498.88*],[*16,282.08*],[*11,642.42*],
[C SQLite],[185.17],[197.75],[957.83],[19,573.17],[9,794.42],
[Lua SQLite],[187.29],[203.79],[964.79],[20,222.00],[8,973.38],
[LP SQLite],[246.58],[397.21],[1,852.88],[24,697.92],[16,913.71],
[LP LMDB],[130.62],[278.04],[1,294.62],[12,257.12],[12,082.58],
[LP Native],[134.17],[280.79],[1,320.54],[13,620.75],[12,599.21],
[LP LZ4],[136.42],[273.25],[1,499.88],[14,184.17],[12,313.50],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*185.79*],[*265.71*],[*1,366.88*],[*18,207.29*],[*9,597.79*],
[C SQLite],[215.79],[254.54],[1,049.46],[22,372.04],[11,048.25],
[Lua SQLite],[213.62],[251.04],[1,103.62],[22,248.75],[10,709.17],
[LP SQLite],[269.38],[394.33],[1,723.29],[29,028.96],[15,615.42],
[LP LMDB],[161.33],[242.25],[938.21],[14,632.62],[9,157.83],
[LP Native],[153.83],[254.29],[1,351.92],[16,791.67],[11,304.83],
[LP LZ4],[167.88],[258.54],[1,466.75],[17,301.46],[11,418.25],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*2.96*],[*3.33*],[*6.17*],[*39.88*],
[C SQLite],[4.88],[6.08],[9.29],[29.29],
[Lua SQLite],[5.46],[8.67],[11.54],[45.88],
[LP SQLite],[6.96],[8.83],[13.12],[77.17],
[LP LMDB],[2.96],[3.67],[9.75],[46.08],
[LP Native],[2.00],[2.17],[5.25],[39.83],
[LP LZ4],[2.46],[2.75],[5.92],[57.04],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.25*],[*1,034.97*],[*–*],[*226.98*],[*0.70*],
[C SQLite],[3.28],[–],[186.61],[–],[1.40],
[Lua SQLite],[4.72],[185.48],[186.61],[–],[1.40],
[LP SQLite],[6.34],[1,015.90],[155.94],[–],[1.97],
[LP LMDB],[7.39],[1,012.46],[–],[–],[3.53],
[LP Native],[5.00],[1,014.68],[–],[154.09],[2.12],
[LP LZ4],[5.19],[1,065.31],[–],[170.73],[0.74],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= Relative latency and throughput
Ratios divide the row’s median latency by encrypted native LuaPersist for the same operation. Below 1.00 means less time. Random throughput includes slow reads across the complete 4,000-get sequence.
== 100,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + AES*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*251,267*],
[C SQLite],[1.52],[0.87],[1.41],[0.30],[182,717],
[Lua SQLite],[1.66],[1.56],[1.52],[0.42],[167,497],
[LP SQLite],[2.08],[4.64],[1.94],[0.67],[130,320],
[LP LMDB],[1.10],[4.06],[0.84],[0.47],[269,836],
[LP Native],[0.85],[1.00],[0.73],[0.72],[342,655],
[LP LZ4],[1.16],[1.00],[0.94],[0.95],[271,302],)

== 10,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + AES*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*328,846*],
[C SQLite],[1.59],[0.83],[1.78],[0.31],[204,271],
[Lua SQLite],[1.86],[1.49],[1.87],[0.45],[178,891],
[LP SQLite],[2.34],[4.34],[2.43],[0.70],[137,456],
[LP LMDB],[1.10],[3.79],[1.04],[0.53],[319,538],
[LP Native],[0.66],[0.92],[0.67],[0.65],[467,878],
[LP LZ4],[0.83],[0.94],[0.83],[0.82],[387,822],)

== Additional measurements
The summary JSON records minimum and maximum whole-phase times, component peaks and counts per second. Native bytes issued include metadata and journal activity. SQL and LMDB write measurements are unavailable on this host path. Absolute file size measures logical extent after deletion.
Run the independent SDK lifecycle workload to examine forced collection, observation, authorization, bounded compaction and cache purges. Those timings are outside the seven-engine contract.
#pagebreak()
= Reading these results
The full run rotates all seven engines through seven positions at each size. Quick and scale are single-round checks. Fresh processes use private stores and disposable encryption keys. Each phase of the CRUD extension closes and reopens the store for verification outside the timed interval.
Latest 20 measures descending retrieval. Write groups touch new test records. Updates change the read flag. Deletes remove the same IDs. A random-100 batch uses one read transaction. The 1,000-row batch uses four groups of 250.
A one-sample bulk phase cannot estimate a tail. The raw CSV includes counts, per-process percentiles, elapsed times and measured native writes. The summary adds groups per second. Garbage collector pauses and cross-provider write amplification are unavailable in this contract. See benchmarks/specification.typ for detailed limitations.
#raw("{\n  \"mode\": \"full\",\n  \"revision\": \"23d21e71867cb001b56ba198d4b6073e9b29440e\",\n  \"os\": \"macOS-26.6.2-arm64-arm-64bit-Mach-O\",\n  \"cpu\": \"Apple M4 Max\",\n  \"libraries\": {\n    \"lua\": \"5.5.1\",\n    \"sqlite3\": \"3.55.0\",\n    \"libzstd\": \"1.6.0\",\n    \"openssl\": \"3.5.10\"\n  },\n  \"compiler\": \"Apple clang version 21.0.0 (clang-2100.4.1.1)\",\n  \"utc\": \"2026-12-26T20:46:03.978402+00:00\",\n  \"sha256\": \"a9a2468cc9156fcdf705f663137f1ebbf4d63bf247a82449e304a8a53b0a3b7a\"\n}",block:true)
