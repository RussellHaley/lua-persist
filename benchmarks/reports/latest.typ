#import "../../docs/style.typ": *
#show: template.with("Matched CRUD",version:"LPS3 / v2")
#set table(inset:3.5pt)
#show table: set text(size:9pt)
= 100,000 messages
#note[Contract v2 · 2026-12-26 · Apple M4 Max · 17b58d5772]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*3.71*],[*3.38*],[*9.92*],[*5.75*],[*7.79*],
[C SQLite],[4.75],[4.04],[7.33],[3.75],[5.38],
[Lua SQLite],[5.00],[4.33],[13.62],[4.83],[5.92],
[LP SQLite],[6.42],[6.17],[43.29],[10.92],[40.38],
[LP LMDB],[3.25],[2.58],[37.96],[6.38],[37.21],
[LP Native],[3.29],[2.96],[9.71],[4.25],[7.67],
[LP LZ4],[4.25],[4.00],[9.75],[6.25],[7.62],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*390.71*],[*377.42*],[*1,303.79*],[*1,152.21*],
[C SQLite],[404.67],[108.42],[3,142.08],[404.75],
[Lua SQLite],[447.58],[151.00],[3,609.71],[774.62],
[LP SQLite],[699.75],[249.08],[5,775.29],[1,373.50],
[LP LMDB],[255.54],[170.38],[2,289.62],[1,555.17],
[LP Native],[284.04],[266.79],[1,272.67],[1,125.62],
[LP LZ4],[361.71],[337.00],[1,316.62],[1,143.12],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*225.33*],[*359.29*],[*1,653.67*],[*23,275.92*],[*13,537.96*],
[C SQLite],[223.67],[258.42],[1,219.83],[23,075.29],[11,477.46],
[Lua SQLite],[215.33],[246.92],[1,215.83],[25,227.46],[12,834.33],
[LP SQLite],[290.83],[517.62],[2,536.42],[29,371.08],[22,082.58],
[LP LMDB],[208.00],[358.04],[1,405.67],[23,869.79],[15,228.25],
[LP Native],[157.46],[249.67],[1,199.83],[14,931.04],[10,358.79],
[LP LZ4],[243.88],[348.75],[2,124.50],[26,958.29],[15,891.58],)

#pagebreak()
= 100,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*194.33*],[*360.88*],[*1,899.42*],[*20,759.21*],[*14,216.17*],
[C SQLite],[196.79],[212.46],[983.58],[21,091.29],[9,273.96],
[Lua SQLite],[210.33],[230.92],[982.79],[24,801.29],[11,523.21],
[LP SQLite],[273.12],[489.50],[2,111.58],[26,834.46],[19,626.88],
[LP LMDB],[164.83],[302.67],[1,502.08],[20,931.46],[17,820.38],
[LP Native],[140.00],[302.58],[1,441.54],[13,958.46],[12,965.96],
[LP LZ4],[193.71],[367.96],[2,209.83],[18,715.50],[16,197.88],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*245.67*],[*340.33*],[*1,649.04*],[*22,130.67*],[*12,544.71*],
[C SQLite],[223.17],[270.42],[1,257.54],[23,408.54],[12,057.00],
[Lua SQLite],[229.00],[283.67],[1,223.29],[24,306.12],[12,352.00],
[LP SQLite],[295.54],[462.12],[2,100.54],[29,162.17],[18,762.46],
[LP LMDB],[232.88],[290.67],[1,275.62],[22,930.79],[12,706.17],
[LP Native],[154.17],[276.46],[1,426.38],[17,540.21],[11,575.83],
[LP LZ4],[218.50],[370.00],[1,892.50],[24,531.38],[14,798.54],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*3.38*],[*6.71*],[*8.58*],[*99.96*],
[C SQLite],[4.04],[6.08],[6.75],[98.75],
[Lua SQLite],[4.33],[5.92],[8.67],[48.83],
[LP SQLite],[6.17],[8.00],[12.25],[112.33],
[LP LMDB],[2.58],[3.67],[10.21],[76.38],
[LP Native],[2.96],[3.62],[6.29],[126.08],
[LP LZ4],[4.00],[4.88],[7.83],[59.96],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.28*],[*1,021.64*],[*–*],[*239.05*],[*6.48*],
[C SQLite],[3.34],[–],[186.86],[–],[14.75],
[Lua SQLite],[4.80],[177.06],[186.86],[–],[14.75],
[LP SQLite],[6.38],[1,068.98],[159.70],[–],[21.64],
[LP LMDB],[36.69],[990.03],[–],[–],[33.64],
[LP Native],[5.19],[1,067.28],[–],[158.11],[21.45],
[LP LZ4],[5.31],[1,043.83],[–],[174.76],[7.70],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= 10,000 messages
#note[Contract v2 · 2026-12-26 · Apple M4 Max · 17b58d5772]
Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.
== Reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*Random*],[*Last 20*],[*Phone*],[*20 IDs*],
[*LP LZ4 + AES*],[*3.08*],[*3.00*],[*9.67*],[*2.50*],[*7.67*],
[C SQLite],[5.08],[4.67],[7.92],[4.67],[6.21],
[Lua SQLite],[5.75],[5.50],[14.96],[5.46],[7.25],
[LP SQLite],[6.83],[6.92],[43.58],[11.71],[39.83],
[LP LMDB],[3.33],[2.83],[36.92],[6.83],[35.88],
[LP Native],[1.96],[2.00],[9.12],[3.54],[7.12],
[LP LZ4],[2.46],[2.46],[9.21],[4.46],[7.04],)

== Read groups, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*100 gets*],[*100 batch*],[*1k gets*],[*1k batch*],
[*LP LZ4 + AES*],[*289.67*],[*263.29*],[*1,283.88*],[*1,142.00*],
[C SQLite],[490.42],[80.96],[3,850.25],[386.04],
[Lua SQLite],[549.00],[121.92],[4,909.58],[766.67],
[LP SQLite],[693.08],[190.04],[6,093.54],[1,312.46],
[LP LMDB],[307.58],[145.21],[3,082.42],[1,530.83],
[LP Native],[192.71],[173.96],[1,270.04],[1,117.62],
[LP LZ4],[238.33],[219.29],[1,281.88],[1,098.79],)

== Create, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*207.42*],[*272.25*],[*1,275.62*],[*19,416.54*],[*11,403.33*],
[C SQLite],[219.96],[259.67],[1,153.42],[24,128.50],[12,000.08],
[Lua SQLite],[230.12],[277.58],[1,187.50],[24,563.88],[13,025.50],
[LP SQLite],[309.17],[483.38],[2,086.79],[32,589.88],[18,858.38],
[LP LMDB],[147.79],[224.96],[971.08],[14,571.50],[10,414.62],
[LP Native],[142.58],[255.54],[1,154.33],[15,118.92],[11,202.92],
[LP LZ4],[188.33],[292.21],[1,430.21],[17,647.92],[10,953.71],)

#pagebreak()
= 10,000 messages · mutations and resources
== Update, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*179.58*],[*297.29*],[*1,541.21*],[*17,863.38*],[*12,684.33*],
[C SQLite],[200.92],[213.96],[959.62],[22,577.67],[11,070.00],
[Lua SQLite],[220.92],[221.12],[1,016.08],[23,978.92],[11,142.50],
[LP SQLite],[246.00],[407.50],[1,952.83],[27,073.92],[18,625.46],
[LP LMDB],[127.92],[274.00],[1,300.58],[12,354.33],[12,482.04],
[LP Native],[134.50],[273.62],[1,395.62],[13,396.54],[12,869.75],
[LP LZ4],[143.42],[286.38],[1,582.79],[14,477.58],[13,073.88],)

== Delete, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*Single*],[*20*],[*100*],[*100 serial*],[*1,000*],
[*LP LZ4 + AES*],[*195.62*],[*276.75*],[*1,340.04*],[*19,112.21*],[*9,950.46*],
[C SQLite],[224.12],[265.21],[1,143.46],[23,763.38],[11,475.62],
[Lua SQLite],[220.54],[280.29],[1,208.29],[24,753.00],[11,823.62],
[LP SQLite],[297.42],[393.92],[1,846.62],[29,947.25],[16,883.29],
[LP LMDB],[153.83],[216.46],[946.42],[14,310.29],[9,304.21],
[LP Native],[150.67],[243.46],[1,360.46],[16,739.83],[11,907.38],
[LP LZ4],[171.46],[253.25],[1,539.12],[17,629.92],[12,062.75],)

== Random single reads, µs
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,),
[*Path*],[*P50*],[*P95*],[*P99*],[*Worst*],
[*LP LZ4 + AES*],[*3.00*],[*3.46*],[*6.88*],[*61.67*],
[C SQLite],[4.67],[5.88],[6.58],[40.54],
[Lua SQLite],[5.50],[6.38],[9.00],[41.71],
[LP SQLite],[6.92],[8.25],[11.92],[51.75],
[LP LMDB],[2.83],[3.75],[9.79],[52.83],
[LP Native],[2.00],[2.25],[5.25],[84.38],
[LP LZ4],[2.46],[2.67],[5.58],[42.71],)

== Resources per process
#table(columns:(1.55fr,1fr,1fr,1fr,1fr,1fr,),align:(left,right,right,right,right,right,),
[*Path*],[*RSS MiB*],[*Lua KiB*],[*SQL KiB*],[*Tree KiB*],[*Disk MiB*],
[*LP LZ4 + AES*],[*7.22*],[*1,032.34*],[*–*],[*226.98*],[*0.70*],
[C SQLite],[3.28],[–],[186.86],[–],[1.40],
[Lua SQLite],[4.66],[177.09],[186.86],[–],[1.40],
[LP SQLite],[6.33],[1,068.47],[156.19],[–],[1.97],
[LP LMDB],[7.42],[1,034.45],[–],[–],[3.53],
[LP Native],[5.03],[1,042.65],[–],[154.09],[2.12],
[LP LZ4],[5.09],[1,069.02],[–],[170.73],[0.74],)

Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.
#pagebreak()
= Reading these results
The full run rotates all seven engines through seven positions at each size. Quick and scale are single-round checks. Fresh processes use private stores and disposable encryption keys. Each phase of the CRUD extension closes and reopens the store for verification outside the timed interval.
Latest 20 measures descending retrieval. Write groups touch new test records. Updates change the read flag. Deletes remove the same IDs. A random-100 batch uses one read transaction. The 1,000-row batch uses four groups of 250.
A one-sample bulk phase cannot estimate a tail. The raw CSV includes counts, per-process percentiles, elapsed times and measured native writes. The summary adds groups per second. Garbage collector pauses and cross-provider write amplification are unavailable in this contract. See benchmarks/specification.typ for detailed limitations.
#raw("{\n  \"mode\": \"full\",\n  \"revision\": \"17b58d577280f7af23ded3dd9da8fa1e8b49ce22\",\n  \"os\": \"macOS-26.6.2-arm64-arm-64bit-Mach-O\",\n  \"cpu\": \"Apple M4 Max\",\n  \"libraries\": {\n    \"lua\": \"5.5.1\",\n    \"sqlite3\": \"3.55.0\",\n    \"libzstd\": \"1.6.0\",\n    \"openssl\": \"3.5.10\"\n  },\n  \"compiler\": \"Apple clang version 21.0.0 (clang-2100.4.1.1)\",\n  \"utc\": \"2026-12-26T18:54:31.275084+00:00\",\n  \"sha256\": \"d157ab34712464c4ad06a01b35a1a7094071e339e78f3369f45873e7278b67a0\"\n}",block:true)
