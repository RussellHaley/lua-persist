#import "../../docs/style.typ": *
#show: template.with("Matched CRUD",version:"LPS3 / v2")
#set table(inset:3.5pt,stroke:(bottom:0.4pt + rgb("#c8d8d8")),fill:(_,y)=>if y==0 {rgb("#eaf5f2")})
#show table: set text(size:9pt)
= 100,000 messages
#note[Contract v2 · 2026-12-27 · Apple M4 Max · 4db6d3d8c8]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*3.42*],[*3.25*],[*9.62*],[*6.29*],[*7.71*],
[C SQLite],[5.58],[5.12],[8.92],[4.71],[6.42],
[Lua SQLite],[6.38],[5.96],[15.71],[5.75],[8.00],
[LP SQLite],[7.25],[7.71],[47.88],[12.04],[44.29],
[LP LMDB],[4.04],[3.42],[38.33],[6.88],[38.00],
[LP Native],[3.17],[3.00],[9.71],[4.21],[7.62],
[LP LZ4],[4.29],[4.04],[9.71],[6.21],[7.58],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*323.75*],[*293.38*],[*1,322.29*],[*995.04*],
[C SQLite],[539.38],[117.58],[4,305.71],[420.67],
[Lua SQLite],[628.00],[163.25],[4,873.42],[794.88],
[LP SQLite],[778.46],[245.92],[5,562.96],[1,226.00],
[LP LMDB],[331.12],[163.38],[3,130.88],[1,365.92],
[LP Native],[285.79],[250.29],[1,280.88],[929.04],
[LP LZ4],[365.17],[332.21],[1,297.92],[961.25],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*219.54*],[*339.12*],[*1,544.00*],[*23,316.04*],[*14,073.08*],
[C SQLite],[239.29],[288.83],[1,468.25],[24,333.83],[12,888.54],
[Lua SQLite],[271.83],[275.96],[1,536.50],[28,286.54],[12,124.46],
[LP SQLite],[292.04],[517.46],[2,459.58],[30,497.12],[24,426.08],
[LP LMDB],[230.96],[313.33],[1,401.42],[22,176.58],[13,436.46],
[LP Native],[157.04],[248.50],[1,392.67],[16,144.00],[11,147.96],
[LP LZ4],[245.54],[353.92],[1,686.75],[21,306.88],[17,769.54],)

#pagebreak()
= 100,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*191.79*],[*350.21*],[*1,779.54*],[*19,093.67*],[*14,782.92*],
[C SQLite],[230.88],[242.92],[1,146.71],[24,912.17],[9,969.58],
[Lua SQLite],[246.96],[229.33],[1,162.79],[24,798.21],[9,830.83],
[LP SQLite],[272.92],[451.67],[2,128.79],[27,933.00],[19,672.54],
[LP LMDB],[177.67],[323.42],[1,736.54],[16,222.71],[14,752.12],
[LP Native],[153.00],[319.38],[1,553.88],[15,308.42],[13,887.25],
[LP LZ4],[201.38],[356.08],[2,008.79],[20,782.42],[18,448.62],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*240.12*],[*372.33*],[*1,613.21*],[*22,105.08*],[*12,620.21*],
[C SQLite],[242.42],[302.62],[1,454.08],[23,608.38],[13,915.00],
[Lua SQLite],[290.62],[317.79],[1,571.75],[24,493.12],[12,692.17],
[LP SQLite],[298.42],[484.08],[2,232.62],[29,182.83],[20,271.21],
[LP LMDB],[228.08],[343.96],[1,573.67],[22,219.29],[12,647.83],
[LP Native],[179.83],[277.88],[1,399.38],[18,573.25],[12,257.62],
[LP LZ4],[233.62],[324.46],[1,825.62],[24,175.42],[16,527.21],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*3.25*],[*4.17*],[*7.75*],[*59.83*],
[C SQLite],[5.12],[6.58],[9.71],[254.29],
[Lua SQLite],[5.96],[7.79],[13.62],[59.96],
[LP SQLite],[7.71],[10.67],[15.96],[1,010.58],
[LP LMDB],[3.42],[4.62],[10.54],[54.04],
[LP Native],[3.00],[3.75],[8.62],[97.21],
[LP LZ4],[4.04],[5.12],[7.58],[51.71],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.42*],[*1,086.91*],[*–*],[*239.05*],[*6.48*],
[C SQLite],[3.36],[–],[186.86],[–],[14.75],
[Lua SQLite],[4.77],[186.63],[186.86],[–],[14.75],
[LP SQLite],[6.42],[1,004.81],[159.70],[–],[21.64],
[LP LMDB],[36.77],[1,037.17],[–],[–],[33.64],
[LP Native],[5.27],[1,079.19],[–],[158.11],[21.45],
[LP LZ4],[5.34],[1,077.43],[–],[174.76],[7.70],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= 10,000 messages
#note[Contract v2 · 2026-12-27 · Apple M4 Max · 4db6d3d8c8]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*3.17*],[*3.04*],[*9.54*],[*2.42*],[*7.50*],
[C SQLite],[3.88],[3.83],[7.21],[3.62],[6.04],
[Lua SQLite],[4.54],[4.42],[13.67],[3.92],[5.92],
[LP SQLite],[6.00],[5.71],[43.29],[10.92],[38.88],
[LP LMDB],[2.58],[2.25],[36.62],[5.88],[35.17],
[LP Native],[2.04],[2.00],[9.17],[3.71],[7.04],
[LP LZ4],[2.50],[2.46],[9.25],[4.42],[7.12],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*296.54*],[*263.58*],[*1,314.17*],[*981.04*],
[C SQLite],[386.62],[84.79],[3,273.46],[391.42],
[Lua SQLite],[494.96],[126.88],[4,365.38],[762.00],
[LP SQLite],[600.42],[184.17],[5,335.08],[1,180.25],
[LP LMDB],[222.33],[129.67],[2,276.54],[1,354.12],
[LP Native],[198.38],[169.17],[1,286.08],[961.25],
[LP LZ4],[242.83],[212.08],[1,284.92],[952.92],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*244.12*],[*317.75*],[*1,505.50*],[*24,738.29*],[*12,716.92*],
[C SQLite],[275.75],[346.88],[1,512.54],[28,237.83],[14,128.00],
[Lua SQLite],[283.88],[339.00],[1,551.62],[30,379.62],[13,974.92],
[LP SQLite],[320.21],[548.08],[2,554.50],[34,353.04],[22,687.33],
[LP LMDB],[158.42],[234.83],[1,019.25],[16,872.25],[10,769.38],
[LP Native],[161.96],[277.83],[1,286.50],[16,892.67],[11,626.96],
[LP LZ4],[221.04],[322.67],[1,658.25],[19,732.38],[12,267.04],)

#pagebreak()
= 10,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*211.25*],[*364.46*],[*1,866.92*],[*20,633.17*],[*14,101.42*],
[C SQLite],[235.67],[320.88],[1,247.75],[25,203.58],[11,342.21],
[Lua SQLite],[254.38],[259.67],[1,231.92],[27,260.96],[11,637.62],
[LP SQLite],[314.08],[515.96],[2,835.71],[29,115.42],[23,246.50],
[LP LMDB],[140.00],[289.96],[1,350.62],[14,401.79],[13,677.96],
[LP Native],[145.62],[296.04],[1,527.46],[14,613.25],[14,366.08],
[LP LZ4],[172.67],[305.17],[1,821.29],[16,968.00],[14,425.54],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*220.25*],[*312.54*],[*1,517.12*],[*21,655.21*],[*10,974.38*],
[C SQLite],[261.79],[361.38],[1,697.79],[28,410.00],[13,939.42],
[Lua SQLite],[265.38],[331.62],[1,500.62],[29,332.92],[15,806.75],
[LP SQLite],[320.00],[523.00],[2,272.54],[32,599.00],[20,355.71],
[LP LMDB],[168.00],[238.50],[1,052.25],[16,151.58],[9,797.25],
[LP Native],[168.21],[278.29],[1,381.12],[18,490.21],[14,168.71],
[LP LZ4],[192.08],[288.71],[1,719.08],[22,169.67],[13,605.25],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*3.04*],[*3.54*],[*7.29*],[*41.67*],
[C SQLite],[3.83],[8.71],[12.17],[116.96],
[Lua SQLite],[4.42],[8.88],[11.67],[77.42],
[LP SQLite],[5.71],[7.58],[15.12],[120.38],
[LP LMDB],[2.25],[2.88],[9.75],[48.38],
[LP Native],[2.00],[2.42],[5.62],[49.54],
[LP LZ4],[2.46],[2.88],[6.50],[44.58],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.36*],[*1,082.42*],[*–*],[*226.98*],[*0.70*],
[C SQLite],[3.42],[–],[186.86],[–],[1.40],
[Lua SQLite],[4.70],[177.13],[186.86],[–],[1.40],
[LP SQLite],[6.52],[1,072.34],[156.19],[–],[1.97],
[LP LMDB],[7.58],[1,047.17],[–],[–],[3.53],
[LP Native],[5.25],[1,071.88],[–],[154.09],[2.12],
[LP LZ4],[5.28],[1,026.19],[–],[170.73],[0.74],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= Relative latency and throughput
Ratios divide the row’s median latency by encrypted native LuaPersist for the same operation. Below 1.00 means less time. Random throughput includes slow reads across the complete 4,000-get sequence.
== 100,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + AES*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*282,600*],
[C SQLite],[1.63],[0.93],[1.67],[0.40],[188,065],
[Lua SQLite],[1.87],[1.63],[1.94],[0.56],[153,292],
[LP SQLite],[2.12],[4.97],[2.40],[0.84],[127,125],
[LP LMDB],[1.18],[3.98],[1.02],[0.56],[270,656],
[LP Native],[0.93],[1.01],[0.88],[0.85],[318,763],
[LP LZ4],[1.26],[1.01],[1.13],[1.13],[258,859],)

== 10,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + AES*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*316,890*],
[C SQLite],[1.22],[0.76],[1.30],[0.32],[203,629],
[Lua SQLite],[1.43],[1.43],[1.67],[0.48],[197,157],
[LP SQLite],[1.90],[4.54],[2.02],[0.70],[161,732],
[LP LMDB],[0.82],[3.84],[0.75],[0.49],[394,855],
[LP Native],[0.65],[0.96],[0.67],[0.64],[456,327],
[LP LZ4],[0.79],[0.97],[0.82],[0.80],[378,819],)

== Additional measurements
The summary JSON records minimum and maximum whole-phase times, component peaks and counts per second. Native bytes issued include metadata and journal activity. SQL and LMDB write measurements are unavailable on this host path. Absolute file size measures logical extent after deletion.
Run the independent SDK lifecycle workload to examine forced collection, observation, authorization, bounded compaction and cache purges. Those timings are outside the seven-engine contract.
#pagebreak()
= Reading these results
The full run rotates all seven engines through seven positions at each size. Quick and scale are single-round checks. Fresh processes use private stores and disposable encryption keys. Each phase of the CRUD extension closes and reopens the store for verification outside the timed interval.
Latest 20 measures descending retrieval. Write groups touch new test records. Updates change the read flag. Deletes remove the same IDs. A random-100 batch uses one read transaction. The 1,000-row batch uses four groups of 250.
A one-sample bulk phase cannot estimate a tail. The raw CSV includes counts, per-process percentiles, elapsed times and measured native writes. The summary adds groups per second. Garbage collector pauses and cross-provider write amplification are unavailable in this contract. See benchmarks/specification.typ for detailed limitations.
#raw("{\n  \"mode\": \"full\",\n  \"revision\": \"4db6d3d8c8baa197dbbacb872b12d685cd1df0c9\",\n  \"os\": \"macOS-26.6.2-arm64-arm-64bit-Mach-O\",\n  \"cpu\": \"Apple M4 Max\",\n  \"libraries\": {\n    \"lua\": \"5.5.1\",\n    \"sqlite3\": \"3.55.0\",\n    \"libzstd\": \"1.6.0\",\n    \"openssl\": \"3.5.10\"\n  },\n  \"compiler\": \"Apple clang version 21.0.0 (clang-2100.4.1.1)\",\n  \"utc\": \"2026-12-27T06:34:10.446828+00:00\",\n  \"sha256\": \"3178996292c527314117cdd6d380f4e41bd264902872f3590f1b58a893bcb06b\"\n}",block:true)
