#import "../../docs/style.typ": *
#show: template.with("Matched CRUD",version:"LPS3 / v3")
#set table(inset:3.5pt,stroke:(bottom:0.4pt + rgb("#c8d8d8")),fill:(_,y)=>if y==0 {rgb("#eaf5f2")})
#show table: set text(size:9pt)
= 100,000 messages
#note[Contract v3 · 2026-12-27 · Apple M4 Max · ae23c1c1de]
Times are per whole group. Each percentile is the median of that percentile across trials. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Mbed TLS and OpenSSL both use AES-256-GCM with LZ4. Mbed TLS is the ratio baseline. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + Mbed TLS*],[*8.08*],[*7.83*],[*9.77*],[*7.04*],[*7.60*],
[LP LZ4 + OpenSSL],[3.31],[3.10],[9.73],[6.10],[7.60],
[C SQLite],[4.71],[4.50],[7.54],[5.02],[5.42],
[Lua SQLite],[6.06],[5.92],[14.94],[5.31],[6.79],
[LP SQLite],[7.75],[6.71],[44.67],[10.67],[40.27],
[LP LMDB],[3.83],[3.04],[37.94],[6.65],[37.23],
[LP Native],[3.12],[2.83],[9.56],[3.96],[7.52],
[LP LZ4],[4.08],[3.77],[9.54],[5.73],[7.46],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + Mbed TLS*],[*799.44*],[*777.06*],[*1,438.52*],[*1,133.69*],
[LP LZ4 + OpenSSL],[308.65],[274.42],[1,265.02],[953.81],
[C SQLite],[490.60],[108.17],[3,704.23],[406.77],
[Lua SQLite],[543.54],[153.17],[4,330.81],[786.62],
[LP SQLite],[640.44],[232.88],[5,432.27],[1,210.10],
[LP LMDB],[270.77],[152.31],[2,343.21],[1,396.25],
[LP Native],[283.77],[247.42],[1,245.90],[915.83],
[LP LZ4],[349.94],[317.52],[1,242.46],[958.38],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + Mbed TLS*],[*284.12*],[*450.02*],[*1,933.38*],[*28,436.60*],[*16,692.83*],
[LP LZ4 + OpenSSL],[200.94],[343.56],[1,695.62],[19,992.50],[13,380.98],
[C SQLite],[241.42],[264.31],[1,277.81],[23,805.60],[12,291.19],
[Lua SQLite],[234.10],[258.50],[1,351.29],[23,779.15],[12,917.88],
[LP SQLite],[285.56],[567.71],[2,313.44],[28,345.17],[22,320.50],
[LP LMDB],[193.15],[290.79],[1,245.77],[17,807.65],[11,934.29],
[LP Native],[150.04],[246.33],[1,372.50],[14,479.04],[10,694.00],
[LP LZ4],[217.12],[348.71],[1,560.54],[20,223.27],[14,665.40],)

#pagebreak()
= 100,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + Mbed TLS*],[*236.27*],[*441.12*],[*2,185.56*],[*24,297.44*],[*17,247.17*],
[LP LZ4 + OpenSSL],[179.96],[343.46],[1,687.60],[18,312.48],[13,865.73],
[C SQLite],[211.77],[234.33],[1,083.96],[21,962.38],[9,792.48],
[Lua SQLite],[222.48],[209.31],[1,136.40],[21,152.21],[9,639.87],
[LP SQLite],[267.06],[430.29],[2,051.40],[25,550.50],[18,391.40],
[LP LMDB],[152.31],[346.65],[1,520.83],[14,556.44],[13,608.94],
[LP Native],[138.71],[328.10],[1,515.33],[13,440.69],[13,137.69],
[LP LZ4],[177.60],[403.96],[1,937.96],[16,899.44],[15,205.46],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + Mbed TLS*],[*293.21*],[*421.46*],[*2,015.73*],[*28,154.23*],[*15,136.44*],
[LP LZ4 + OpenSSL],[222.04],[347.46],[1,536.00],[20,005.17],[12,356.71],
[C SQLite],[220.98],[280.15],[1,274.31],[24,033.52],[12,455.58],
[Lua SQLite],[220.44],[281.02],[1,400.08],[23,095.12],[11,959.06],
[LP SQLite],[283.65],[440.60],[2,370.75],[28,219.02],[18,188.40],
[LP LMDB],[222.15],[299.04],[1,161.04],[18,882.67],[10,743.02],
[LP Native],[154.00],[295.87],[1,327.92],[17,303.63],[11,767.19],
[LP LZ4],[208.98],[325.40],[1,637.33],[20,921.46],[13,396.75],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + Mbed TLS*],[*7.83*],[*10.08*],[*21.50*],[*79.08*],
[LP LZ4 + OpenSSL],[3.10],[4.15],[7.90],[59.17],
[C SQLite],[4.50],[6.50],[8.88],[63.71],
[Lua SQLite],[5.92],[9.31],[12.94],[78.29],
[LP SQLite],[6.71],[9.02],[13.21],[76.88],
[LP LMDB],[3.04],[4.19],[10.06],[47.29],
[LP Native],[2.83],[3.67],[6.27],[50.88],
[LP LZ4],[3.77],[4.92],[7.42],[82.50],)

== Random batches of 100, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + Mbed TLS*],[*777.06*],[*878.35*],[*1,121.04*],[*1,194.42*],
[LP LZ4 + OpenSSL],[274.42],[357.15],[606.17],[691.83],
[C SQLite],[108.17],[124.48],[132.19],[217.58],
[Lua SQLite],[153.17],[172.12],[184.62],[219.54],
[LP SQLite],[232.88],[314.17],[536.73],[2,111.46],
[LP LMDB],[152.31],[235.06],[579.25],[612.88],
[LP Native],[247.42],[335.40],[593.75],[1,805.04],
[LP LZ4],[317.52],[401.46],[722.98],[7,761.67],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + Mbed TLS*],[*7.30*],[*1,085.56*],[*–*],[*239.66*],[*6.48*],
[LP LZ4 + OpenSSL],[7.33],[1,082.14],[–],[239.05],[6.48],
[C SQLite],[3.38],[–],[186.86],[–],[14.75],
[Lua SQLite],[4.86],[178.43],[186.86],[–],[14.75],
[LP SQLite],[6.55],[1,079.21],[159.70],[–],[21.64],
[LP LMDB],[36.73],[1,049.87],[–],[–],[33.64],
[LP Native],[5.30],[1,074.91],[–],[158.11],[21.45],
[LP LZ4],[5.36],[1,053.52],[–],[174.77],[7.70],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= 10,000 messages
#note[Contract v3 · 2026-12-27 · Apple M4 Max · ae23c1c1de]
Times are per whole group. Each percentile is the median of that percentile across trials. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Mbed TLS and OpenSSL both use AES-256-GCM with LZ4. Mbed TLS is the ratio baseline. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + Mbed TLS*],[*7.56*],[*7.69*],[*9.67*],[*2.42*],[*7.71*],
[LP LZ4 + OpenSSL],[2.83],[2.85],[9.56],[2.42],[7.67],
[C SQLite],[4.15],[3.73],[6.83],[3.29],[4.83],
[Lua SQLite],[4.21],[4.71],[13.62],[4.06],[6.19],
[LP SQLite],[6.67],[6.31],[42.38],[10.83],[39.38],
[LP LMDB],[2.67],[2.31],[36.08],[5.62],[35.69],
[LP Native],[1.85],[1.96],[9.15],[3.48],[7.10],
[LP LZ4],[2.38],[2.46],[9.35],[4.46],[7.17],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + Mbed TLS*],[*726.69*],[*700.08*],[*1,443.85*],[*1,139.96*],
[LP LZ4 + OpenSSL],[277.19],[242.94],[1,257.60],[951.38],
[C SQLite],[369.75],[80.33],[3,702.06],[384.31],
[Lua SQLite],[451.31],[122.85],[3,748.25],[779.77],
[LP SQLite],[570.85],[176.38],[4,912.94],[1,149.23],
[LP LMDB],[218.06],[130.23],[2,262.87],[1,329.00],
[LP Native],[191.77],[160.81],[1,241.21],[933.29],
[LP LZ4],[240.94],[207.56],[1,259.04],[924.58],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + Mbed TLS*],[*252.35*],[*315.85*],[*1,552.69*],[*23,658.00*],[*13,301.71*],
[LP LZ4 + OpenSSL],[198.35],[250.44],[1,213.71],[17,592.27],[10,452.83],
[C SQLite],[219.83],[275.08],[1,085.79],[24,757.62],[11,752.04],
[Lua SQLite],[216.98],[270.52],[1,144.08],[25,224.71],[12,464.04],
[LP SQLite],[283.06],[433.27],[2,140.79],[28,806.54],[18,959.25],
[LP LMDB],[134.04],[229.77],[1,032.54],[14,331.77],[10,102.92],
[LP Native],[141.33],[242.67],[1,116.65],[15,066.10],[10,449.77],
[LP LZ4],[171.02],[275.12],[1,323.63],[16,614.88],[10,170.52],)

#pagebreak()
= 10,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + Mbed TLS*],[*226.67*],[*352.00*],[*1,779.52*],[*20,974.48*],[*13,769.19*],
[LP LZ4 + OpenSSL],[175.08],[283.81],[1,439.23],[16,076.62],[11,730.33],
[C SQLite],[182.58],[202.98],[986.58],[21,358.75],[9,609.08],
[Lua SQLite],[219.98],[220.94],[982.35],[21,060.44],[9,085.54],
[LP SQLite],[243.73],[430.25],[1,933.38],[25,107.79],[18,029.06],
[LP LMDB],[127.10],[291.67],[1,329.29],[11,658.54],[12,275.77],
[LP Native],[130.81],[277.48],[1,329.46],[13,161.92],[13,002.12],
[LP LZ4],[137.50],[272.19],[1,502.54],[13,566.96],[12,800.73],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + Mbed TLS*],[*236.90*],[*326.04*],[*1,605.10*],[*23,373.69*],[*11,188.60*],
[LP LZ4 + OpenSSL],[181.29],[249.52],[1,222.42],[16,970.15],[9,049.94],
[C SQLite],[235.29],[258.02],[1,126.98],[22,415.48],[12,034.69],
[Lua SQLite],[214.79],[261.44],[1,411.27],[23,810.40],[11,738.79],
[LP SQLite],[257.48],[417.35],[1,899.60],[28,887.48],[17,076.08],
[LP LMDB],[157.58],[232.04],[984.79],[13,879.02],[9,084.25],
[LP Native],[147.96],[244.00],[1,270.23],[16,543.90],[11,452.90],
[LP LZ4],[164.50],[249.00],[1,391.38],[16,818.96],[11,079.44],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + Mbed TLS*],[*7.69*],[*9.21*],[*11.44*],[*48.12*],
[LP LZ4 + OpenSSL],[2.85],[3.27],[6.33],[40.58],
[C SQLite],[3.73],[7.46],[8.83],[85.04],
[Lua SQLite],[4.71],[8.75],[11.38],[47.92],
[LP SQLite],[6.31],[9.54],[12.10],[110.96],
[LP LMDB],[2.31],[3.10],[9.04],[45.88],
[LP Native],[1.96],[2.25],[5.38],[40.08],
[LP LZ4],[2.46],[2.88],[6.12],[42.50],)

== Random batches of 100, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + Mbed TLS*],[*700.08*],[*789.25*],[*994.33*],[*1,038.12*],
[LP LZ4 + OpenSSL],[242.94],[321.06],[545.85],[557.88],
[C SQLite],[80.33],[88.83],[93.65],[121.25],
[Lua SQLite],[122.85],[136.04],[142.56],[153.79],
[LP SQLite],[176.38],[257.29],[488.02],[508.08],
[LP LMDB],[130.23],[216.40],[432.92],[471.58],
[LP Native],[160.81],[242.69],[472.58],[510.71],
[LP LZ4],[207.56],[289.44],[523.35],[568.17],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + Mbed TLS*],[*7.27*],[*1,072.99*],[*–*],[*227.59*],[*0.70*],
[LP LZ4 + OpenSSL],[7.20],[1,052.55],[–],[226.98],[0.70],
[C SQLite],[3.33],[–],[186.86],[–],[1.40],
[Lua SQLite],[4.69],[200.29],[186.86],[–],[1.40],
[LP SQLite],[6.45],[1,071.66],[156.19],[–],[1.97],
[LP LMDB],[7.46],[1,040.61],[–],[–],[3.53],
[LP Native],[5.10],[1,079.35],[–],[154.09],[2.12],
[LP LZ4],[5.31],[1,051.79],[–],[170.74],[0.74],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= Relative latency and throughput
Ratios divide the row’s median latency by encrypted native LuaPersist for the same operation. Below 1.00 means less time. Random throughput includes slow reads across the complete 4,000-get sequence.
== 100,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + Mbed TLS*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*118,992*],
[LP LZ4 + OpenSSL],[0.41],[1.00],[0.39],[0.35],[295,308],
[C SQLite],[0.58],[0.77],[0.61],[0.14],[207,966],
[Lua SQLite],[0.75],[1.53],[0.68],[0.20],[160,925],
[LP SQLite],[0.96],[4.57],[0.80],[0.30],[138,704],
[LP LMDB],[0.47],[3.88],[0.34],[0.20],[303,839],
[LP Native],[0.39],[0.98],[0.35],[0.32],[338,516],
[LP LZ4],[0.51],[0.98],[0.44],[0.41],[266,412],)

== 10,000 messages
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Last 20*],[*100 gets*],[*100 batch*],[*Gets/s*],
[*LP LZ4 + Mbed TLS*],[*1.00*],[*1.00*],[*1.00*],[*1.00*],[*132,960*],
[LP LZ4 + OpenSSL],[0.37],[0.99],[0.38],[0.35],[340,773],
[C SQLite],[0.55],[0.71],[0.51],[0.11],[224,580],
[Lua SQLite],[0.56],[1.41],[0.62],[0.18],[195,669],
[LP SQLite],[0.88],[4.38],[0.79],[0.25],[147,551],
[LP LMDB],[0.35],[3.73],[0.30],[0.19],[384,170],
[LP Native],[0.25],[0.95],[0.26],[0.23],[472,432],
[LP LZ4],[0.31],[0.97],[0.33],[0.30],[385,460],)

== Additional measurements
The summary JSON records minimum and maximum whole-phase times, component peaks and counts per second. Native bytes issued include metadata and journal activity. SQL and LMDB write measurements are unavailable on this host path. Absolute file size measures logical extent after deletion.
Run the independent SDK lifecycle workload to examine forced collection, observation, authorization, bounded compaction and cache purges. Those timings are outside the eight-engine contract.
#pagebreak()
= Reading these results
The full run rotates all eight engines through eight positions at each size. Quick and scale are single-round checks. Fresh processes use private stores and disposable encryption keys. Each phase of the CRUD extension closes and reopens the store for verification outside the timed interval.
Latest 20 measures descending retrieval. Write groups touch new test records. Updates change the read flag. Deletes remove the same IDs. A random-100 batch uses one read transaction. The 1,000-row batch uses four groups of 250.
A one-sample bulk phase cannot estimate a tail. The raw CSV includes counts, per-process percentiles, elapsed times and measured native writes. The summary adds groups per second. Garbage collector pauses and cross-provider write amplification are unavailable in this contract. See benchmarks/specification.typ for detailed limitations.
#raw("{\n  \"mode\": \"full\",\n  \"revision\": \"ae23c1c1de97d3d9fbff9d841c87b6ddb647d0b4\",\n  \"os\": \"macOS-26.6.2-arm64-arm-64bit-Mach-O\",\n  \"cpu\": \"Apple M4 Max\",\n  \"libraries\": {\n    \"lua\": \"5.5.1\",\n    \"sqlite3\": \"3.55.0\",\n    \"libzstd\": \"1.6.0\",\n    \"openssl\": \"3.5.10\"\n  },\n  \"compiler\": \"Apple clang version 21.0.0 (clang-2100.4.1.1)\",\n  \"utc\": \"2026-12-27T07:07:49.251292+00:00\",\n  \"sha256\": \"946b8eb1e13838947530d5227dbad513a8c10d687e2bf003489088d9870aa3ef\"\n}",block:true)
