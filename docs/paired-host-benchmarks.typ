#import "style.typ": *

#show: template.with("Paired standalone host benchmarks", version: "LPS3 / v3")

#show table: set text(size: 8.5pt)

= Matched CRUD and capacity

The clean standalone SDK snapshot `ae23c1c1de` ran 128 fresh processes and produced 3,840 phase summaries on Apple M4 Max. The matched README tables and `benchmarks/reports/latest.typ` compare eight engines at 10,000 and 100,000 messages. Mbed TLS is the encrypted baseline. The equivalent OpenSSL arm uses the same LPS3 format, AES-256-GCM, LZ4, 32-page pool, inputs and transaction schedule. Both key-file arms use host OpenSSL entropy. Handset and board trials are separate.

Peak RSS includes runtime and library pages. Allocator peaks can overlap RSS. Disk is logical file size. The synthetic message text compresses well. Times and resource counters describe this host and fixture.

#table(columns: 8,
  table.header([*Rows*],[*Path*],[*Get µs*],[*Last 20 µs*],[*Batch p50 µs*],[*Batch p95 µs*],[*RSS MiB*],[*Disk MiB*]),
  [10,000],[Mbed TLS],[7.56],[9.67],[700.08],[789.25],[7.27],[0.70],
  [10,000],[OpenSSL],[2.83],[9.56],[242.94],[321.06],[7.20],[0.70],
  [10,000],[C SQLite],[4.15],[6.83],[80.33],[88.83],[3.33],[1.40],
  [100,000],[Mbed TLS],[8.08],[9.77],[777.06],[878.35],[7.30],[6.48],
  [100,000],[OpenSSL],[3.31],[9.73],[274.42],[357.15],[7.33],[6.48],
  [100,000],[C SQLite],[4.71],[7.54],[108.17],[124.48],[3.38],[14.75],
)

== Million-message runs

One fresh process per provider runs the complete CRUD phases. This scale check gives one process-level observation for each provider. The capacity and security launchers used the supplemental snapshot recorded in the evidence manifest.

#table(columns: 7,
  table.header([*Provider*],[*Get µs*],[*Last 20 µs*],[*Batch 100 µs*],[*RSS MiB*],[*Lua peak MiB*],[*File MiB*]),
  [Mbed TLS],[20.21],[10.17],[2038.71],[7.703],[1.051],[60.151],
  [OpenSSL],[6.83],[10.12],[625.96],[7.625],[1.058],[60.097],
)

== Reproduce

Use `make verify benchmark-quick benchmark-full benchmark-scale benchmark-sdk benchmark-types benchmark-read-profile benchmark-crypto-mac sensitive-profile benchmark-security` on a quiet host without make job parallelism. Run `python3 benchmarks/retire.py`, then `python3 benchmarks/offline.py --rows 10000 --crypto mbedtls --output build/benchmarks/offline-10000-mbedtls.json` then run the other three combinations of 10,000 and 100,000 rows with Mbed TLS and OpenSSL. Use a separate output file for each combination. The supplemental trial inputs live under `benchmarks/results/paired-host/`. The archive tracks hashes.

#pagebreak()

= GetMany read attribution

Each provider reads the same seeded LPS3 file and ID schedule. At 100,000 rows, batches are spread across the primary tree. Latest 20 takes a bounded ordered walk over a small working set. Indexed point routing and an ordered range have different page reuse. Page loads are native cache misses across 40 batches and can be served by the OS cache.

Mbed TLS took 830.50 µs for the SDK batch and 775.04 µs for the pre-keyed raw fetch. The latter recorded 4,042 page loads across 40 batches.

OpenSSL took 259.17 µs for the SDK batch and 208.83 µs for the pre-keyed raw fetch. The latter recorded 4,042 page loads across 40 batches.

The raw and resident phases start in separate processes. They help attribute costs and can have different cache and allocation state. Treat each timing as an independent observation.

#table(columns: 8,
  table.header([*Rows*],[*Provider*],[*Phase*],[*P50 µs*],[*P95 µs*],[*Page loads*],[*RSS MiB*],[*File MiB*]),
  [10,000],[Mbed TLS],[api],[768.62],[895.25],[3,676],[5.109],[0.536],
  [10,000],[Mbed TLS],[fetch],[735.25],[798.54],[3,676],[4.938],[0.536],
  [10,000],[Mbed TLS],[prekey_fetch],[711.71],[762.04],[3,676],[4.969],[0.536],
  [10,000],[Mbed TLS],[resident_wrapped],[29.17],[62.88],[0],[6.562],[0.536],
  [10,000],[Mbed TLS],[resident_direct],[23.17],[45.08],[0],[6.578],[0.536],
  [10,000],[Mbed TLS],[api_direct],[757.46],[897.58],[3,676],[5.109],[0.536],
  [10,000],[OpenSSL],[api],[233.29],[334.96],[3,676],[6.969],[0.536],
  [10,000],[OpenSSL],[fetch],[209.25],[243.88],[3,676],[6.750],[0.536],
  [10,000],[OpenSSL],[prekey_fetch],[186.50],[207.46],[3,676],[6.859],[0.536],
  [10,000],[OpenSSL],[resident_wrapped],[28.58],[64.04],[0],[8.469],[0.536],
  [10,000],[OpenSSL],[resident_direct],[23.38],[43.21],[0],[8.516],[0.536],
  [10,000],[OpenSSL],[api_direct],[240.96],[360.12],[3,676],[7.000],[0.536],
  [100,000],[Mbed TLS],[api],[830.50],[969.62],[4,042],[5.172],[4.973],
  [100,000],[Mbed TLS],[fetch],[803.88],[897.54],[4,042],[5.000],[4.973],
  [100,000],[Mbed TLS],[prekey_fetch],[775.04],[843.33],[4,042],[5.016],[4.973],
  [100,000],[Mbed TLS],[resident_wrapped],[28.67],[52.00],[0],[6.656],[4.973],
  [100,000],[Mbed TLS],[resident_direct],[22.83],[60.75],[0],[6.672],[4.973],
  [100,000],[Mbed TLS],[api_direct],[831.67],[949.50],[4,042],[5.203],[4.973],
  [100,000],[OpenSSL],[api],[259.17],[373.25],[4,042],[7.078],[4.973],
  [100,000],[OpenSSL],[fetch],[233.71],[280.92],[4,042],[6.891],[4.973],
  [100,000],[OpenSSL],[prekey_fetch],[208.83],[246.00],[4,042],[6.875],[4.973],
  [100,000],[OpenSSL],[resident_wrapped],[28.62],[50.50],[0],[8.562],[4.973],
  [100,000],[OpenSSL],[resident_direct],[22.79],[55.88],[0],[8.562],[4.973],
  [100,000],[OpenSSL],[api_direct],[262.08],[356.00],[4,042],[7.078],[4.973],
)

The independent resident decoder times batches of 1,000 calls and divides the percentiles by 1,000. It opens no database.

#table(columns: 4,
  table.header([*Phase*],[*P50 ns per call*],[*P95 ns per call*],[*RSS MiB*]),
  [integer_scalar],[67.25],[72.50],[3.094],
  [float_scalar],[66.92],[74.17],[3.094],
  [integer_record],[131.75],[142.38],[3.094],
  [float_record],[133.21],[147.50],[3.094],
)

#pagebreak()

= SDK lifecycle

Seven trials per provider. Lua memory is live after the forced collection outside each timed phase.

#table(columns: 7,
  table.header([*Provider*],[*Phase*],[*P50 µs*],[*P95 µs*],[*Lua after GC KiB*],[*Native peak KiB*],[*File MiB*]),
  [Mbed TLS],[growth25],[265.92],[316.67],[210.79],[215.52],[0.075],
  [Mbed TLS],[reopen],[241.62],[284.67],[213.23],[116.95],[0.075],
  [Mbed TLS],[cold],[13.04],[14.00],[210.98],[116.95],[0.075],
  [Mbed TLS],[warm],[0.92],[1.04],[210.94],[116.95],[0.075],
  [Mbed TLS],[count],[1215.67],[1330.42],[210.86],[183.33],[0.075],
  [Mbed TLS],[filtered],[891.08],[961.25],[210.86],[183.33],[0.075],
  [Mbed TLS],[range],[8.38],[18.71],[210.93],[183.33],[0.075],
  [Mbed TLS],[rollback],[11.75],[15.54],[211.00],[199.42],[0.075],
  [Mbed TLS],[autocommit],[131.54],[193.67],[211.73],[199.42],[0.077],
  [Mbed TLS],[draft],[132.79],[187.00],[216.45],[199.42],[0.077],
  [Mbed TLS],[observe],[160.42],[207.12],[223.31],[199.42],[0.075],
  [Mbed TLS],[delete10],[215.42],[256.21],[217.13],[215.52],[0.079],
  [Mbed TLS],[compact],[2082.50],[2082.50],[217.07],[215.52],[0.033],
  [Mbed TLS],[authorized],[36.75],[58.25],[—],[—],[—],
  [Mbed TLS],[denied],[1.33],[2.12],[—],[—],[—],
  [OpenSSL],[growth25],[244.04],[295.75],[210.79],[214.91],[0.075],
  [OpenSSL],[reopen],[227.17],[280.92],[213.22],[116.35],[0.075],
  [OpenSSL],[cold],[4.50],[5.04],[210.97],[116.35],[0.075],
  [OpenSSL],[warm],[0.92],[1.00],[210.93],[116.35],[0.075],
  [OpenSSL],[count],[1115.75],[1204.96],[210.86],[182.73],[0.075],
  [OpenSSL],[filtered],[794.54],[865.33],[210.86],[182.73],[0.075],
  [OpenSSL],[range],[8.25],[20.17],[210.92],[182.73],[0.075],
  [OpenSSL],[rollback],[11.42],[14.54],[210.99],[198.82],[0.075],
  [OpenSSL],[autocommit],[123.79],[182.79],[211.72],[198.82],[0.077],
  [OpenSSL],[draft],[115.88],[163.62],[216.44],[198.82],[0.077],
  [OpenSSL],[observe],[138.54],[191.62],[223.30],[198.82],[0.075],
  [OpenSSL],[delete10],[190.96],[230.75],[217.13],[214.91],[0.079],
  [OpenSSL],[compact],[1982.83],[1982.83],[217.06],[214.91],[0.033],
  [OpenSSL],[authorized],[37.21],[62.29],[—],[—],[—],
  [OpenSSL],[denied],[1.33],[1.75],[—],[—],[—],
)

#pagebreak()

= Integer and float records

Each latency pair shows integer / binary64 P50 in microseconds. Six managed configurations ran seven paired trials at 10,000 records.

#table(columns: 7,
  table.header([*Configuration*],[*Get*],[*Latest 20*],[*Batch 100*],[*Create*],[*Update*],[*Delete*]),
  [Mbed TLS],[3.50 / 3.50],[7.75 / 7.58],[238.79 / 250.75],[136.71 / 137.71],[127.83 / 128.62],[138.54 / 132.75],
  [OpenSSL],[2.88 / 3.00],[7.62 / 7.50],[196.54 / 218.17],[116.46 / 118.92],[112.29 / 106.88],[114.75 / 112.04],
  [SDK + SQLite],[5.62 / 5.71],[40.38 / 40.58],[132.42 / 125.92],[266.08 / 259.12],[235.33 / 222.88],[235.12 / 244.29],
  [SDK + LMDB],[1.75 / 1.88],[31.75 / 32.25],[96.50 / 100.08],[99.79 / 96.62],[111.54 / 95.62],[139.58 / 100.21],
  [Native],[1.83 / 1.79],[6.79 / 7.71],[131.96 / 132.33],[102.38 / 103.79],[88.71 / 98.04],[104.12 / 98.83],
  [Native LZ4],[2.50 / 2.50],[6.79 / 7.62],[195.04 / 186.83],[120.71 / 117.46],[102.33 / 98.25],[110.71 / 116.88],
)

#table(columns: 7,
  table.header([*Configuration*],[*Field*],[*RSS MiB*],[*Lua peak MiB*],[*Seeded MiB*],[*Updated MiB*],[*Final MiB*]),
  [Mbed TLS],[integer],[6.547],[0.638],[0.109],[0.110],[0.111],
  [Mbed TLS],[float],[6.516],[0.645],[0.112],[0.114],[0.114],
  [OpenSSL],[integer],[6.562],[0.638],[0.109],[0.109],[0.111],
  [OpenSSL],[float],[6.531],[0.607],[0.112],[0.114],[0.114],
  [SDK + SQLite],[integer],[5.438],[0.626],[0.621],[0.629],[0.629],
  [SDK + SQLite],[float],[5.406],[0.617],[0.664],[0.672],[0.672],
  [SDK + LMDB],[integer],[4.359],[0.650],[1.109],[1.141],[1.203],
  [SDK + LMDB],[float],[4.375],[0.646],[1.156],[1.172],[1.203],
  [Native],[integer],[4.344],[0.620],[0.613],[0.617],[0.625],
  [Native],[float],[4.344],[0.623],[0.664],[0.668],[0.668],
  [Native LZ4],[integer],[4.438],[0.625],[0.260],[0.264],[0.265],
  [Native LZ4],[float],[4.359],[0.617],[0.270],[0.284],[0.284],
)

#pagebreak()

= Opaque-key Mac crypto fixture

The providers use the same opaque key-reference fixture and workload. Stack is high-water use on a colored 256 KiB thread stack.

#table(columns: 4,
  table.header([*Provider*],[*Phase*],[*P50 µs*],[*P95 µs*]),
  [Mbed TLS],[seed25],[275.83],[337.79],
  [Mbed TLS],[get],[8.50],[10.04],
  [Mbed TLS],[latest20],[8.33],[14.79],
  [Mbed TLS],[many100],[763.25],[870.00],
  [Mbed TLS],[create1],[208.00],[250.67],
  [Mbed TLS],[update1],[170.50],[199.42],
  [Mbed TLS],[delete1],[204.29],[238.33],
  [OpenSSL],[seed25],[245.83],[296.67],
  [OpenSSL],[get],[2.92],[3.62],
  [OpenSSL],[latest20],[8.50],[15.33],
  [OpenSSL],[many100],[238.08],[331.46],
  [OpenSSL],[create1],[172.92],[212.83],
  [OpenSSL],[update1],[135.62],[157.33],
  [OpenSSL],[delete1],[168.33],[194.08],
)

#table(columns: 5,
  table.header([*Provider*],[*RSS MiB*],[*Lua peak MiB*],[*Stack KiB*],[*File KiB*]),
  [Mbed TLS],[5.203],[0.900],[20.70],[558.0],
  [OpenSSL],[6.984],[0.885],[20.70],[558.0],
)

#pagebreak()

= Security modes

Standard and Private use opaque callbacks and the same bounded 32-page host implementation. Seven trials alternate provider and mode order. Secret is an inert admission control with no database. These are host mode measurements.

#table(columns: 8,
  table.header([*Mode*],[*Provider*],[*Phase*],[*P50 µs*],[*P95 µs*],[*RSS MiB*],[*Lua peak MiB*],[*File MiB*]),
  [standard],[Mbed TLS],[point],[3.46],[4.25],[4.875],[0.725],[0.059],
  [standard],[Mbed TLS],[projected],[11.92],[18.54],[4.875],[0.725],[0.059],
  [standard],[Mbed TLS],[batch100],[291.25],[364.79],[4.875],[0.725],[0.059],
  [standard],[Mbed TLS],[ordered20],[47.21],[69.33],[4.875],[0.725],[0.059],
  [standard],[Mbed TLS],[insert100],[121.88],[167.29],[4.875],[0.725],[0.059],
  [standard],[Mbed TLS],[update100],[124.29],[142.21],[4.875],[0.725],[0.059],
  [standard],[Mbed TLS],[delete100],[129.88],[157.50],[4.875],[0.725],[0.059],
  [standard],[Mbed TLS],[reopen],[235.21],[280.58],[4.875],[0.725],[0.059],
  [standard],[OpenSSL],[point],[2.83],[3.25],[6.781],[0.725],[0.059],
  [standard],[OpenSSL],[projected],[11.29],[17.50],[6.781],[0.725],[0.059],
  [standard],[OpenSSL],[batch100],[221.75],[299.88],[6.781],[0.725],[0.059],
  [standard],[OpenSSL],[ordered20],[47.04],[67.92],[6.781],[0.725],[0.059],
  [standard],[OpenSSL],[insert100],[105.04],[145.58],[6.781],[0.725],[0.059],
  [standard],[OpenSSL],[update100],[107.38],[125.79],[6.781],[0.725],[0.059],
  [standard],[OpenSSL],[delete100],[115.38],[143.67],[6.781],[0.725],[0.059],
  [standard],[OpenSSL],[reopen],[215.96],[244.75],[6.781],[0.725],[0.059],
  [private],[Mbed TLS],[point],[37.79],[56.25],[5.297],[0.825],[0.059],
  [private],[Mbed TLS],[projected],[37.42],[55.46],[5.297],[0.825],[0.059],
  [private],[Mbed TLS],[batch100],[508.96],[604.75],[5.297],[0.825],[0.059],
  [private],[Mbed TLS],[ordered20],[133.83],[217.12],[5.297],[0.825],[0.059],
  [private],[Mbed TLS],[insert100],[161.12],[228.00],[5.297],[0.825],[0.059],
  [private],[Mbed TLS],[update100],[198.62],[266.58],[5.297],[0.825],[0.059],
  [private],[Mbed TLS],[delete100],[204.96],[270.38],[5.297],[0.825],[0.059],
  [private],[Mbed TLS],[deny],[1.42],[1.79],[5.297],[0.825],[0.059],
  [private],[Mbed TLS],[reopen],[240.71],[299.75],[5.297],[0.825],[0.059],
  [private],[OpenSSL],[point],[36.96],[57.50],[7.141],[0.825],[0.059],
  [private],[OpenSSL],[projected],[36.67],[54.38],[7.141],[0.825],[0.059],
  [private],[OpenSSL],[batch100],[451.12],[529.62],[7.141],[0.825],[0.059],
  [private],[OpenSSL],[ordered20],[131.33],[214.67],[7.141],[0.825],[0.059],
  [private],[OpenSSL],[insert100],[149.04],[219.50],[7.141],[0.825],[0.059],
  [private],[OpenSSL],[update100],[180.25],[249.88],[7.141],[0.825],[0.059],
  [private],[OpenSSL],[delete100],[190.71],[251.50],[7.141],[0.825],[0.059],
  [private],[OpenSSL],[deny],[1.42],[1.83],[7.141],[0.825],[0.059],
  [private],[OpenSSL],[reopen],[228.62],[279.79],[7.141],[0.825],[0.059],
  [secret],[Inert],[invoke],[1.08],[1.42],[2.531],[0.484],[0.000],
  [secret],[Inert],[deny],[1.29],[1.62],[2.531],[0.484],[0.000],
  [secret],[Inert],[reopen],[2.79],[4.12],[2.531],[0.484],[0.000],
)

== Sensitive host runtime

Eight fresh trials per provider and collector use a bounded 8 MiB arena. Host fixture crypto contexts are outside the arena. Both Lua GC modes are represented.

#table(columns: 8,
  table.header([*Provider*],[*GC*],[*Phase*],[*P50 µs*],[*P95 µs*],[*RSS MiB*],[*Arena peak MiB*],[*File MiB*]),
  [Mbed TLS],[Incremental],[open],[7690.69],[7690.69],[14.578],[1.077],[0.029],
  [Mbed TLS],[Incremental],[deny],[0.23],[0.25],[14.578],[1.077],[0.029],
  [Mbed TLS],[Incremental],[point],[86.21],[107.38],[14.578],[1.077],[0.029],
  [Mbed TLS],[Incremental],[update100],[196.67],[287.92],[14.578],[1.077],[0.029],
  [Mbed TLS],[Incremental],[close],[2568.71],[2568.71],[14.578],[1.077],[0.029],
  [Mbed TLS],[Generational],[open],[7790.35],[7790.35],[14.578],[0.632],[0.029],
  [Mbed TLS],[Generational],[deny],[0.21],[0.25],[14.578],[0.632],[0.029],
  [Mbed TLS],[Generational],[point],[107.04],[137.92],[14.578],[0.632],[0.029],
  [Mbed TLS],[Generational],[update100],[287.25],[339.00],[14.578],[0.632],[0.029],
  [Mbed TLS],[Generational],[close],[2596.37],[2596.37],[14.578],[0.632],[0.029],
  [OpenSSL],[Incremental],[open],[8016.88],[8016.88],[14.602],[1.076],[0.029],
  [OpenSSL],[Incremental],[deny],[0.23],[0.25],[14.602],[1.076],[0.029],
  [OpenSSL],[Incremental],[point],[87.54],[109.50],[14.602],[1.076],[0.029],
  [OpenSSL],[Incremental],[update100],[196.75],[285.38],[14.602],[1.076],[0.029],
  [OpenSSL],[Incremental],[close],[2583.81],[2583.81],[14.602],[1.076],[0.029],
  [OpenSSL],[Generational],[open],[7842.46],[7842.46],[14.602],[0.633],[0.029],
  [OpenSSL],[Generational],[deny],[0.25],[0.25],[14.602],[0.633],[0.029],
  [OpenSSL],[Generational],[point],[109.23],[140.90],[14.602],[0.633],[0.029],
  [OpenSSL],[Generational],[update100],[274.60],[327.31],[14.602],[0.633],[0.029],
  [OpenSSL],[Generational],[close],[2632.31],[2632.31],[14.602],[0.633],[0.029],
)

#pagebreak()

= Trusted retirement and offline rebuild

#table(columns: 8,
  table.header([*Provider*],[*Arm*],[*Phase*],[*P50 µs*],[*P95 µs*],[*RSS MiB*],[*Lua peak MiB*],[*File MiB*]),
  [Mbed TLS],[baseline],[read],[32.54],[80.38],[6.281],[0.558],[0.083],
  [Mbed TLS],[baseline],[update],[163.79],[215.75],[6.281],[0.558],[0.083],
  [Mbed TLS],[baseline],[cleanup],[139.54],[162.58],[6.281],[0.558],[0.083],
  [Mbed TLS],[candidate],[read],[34.58],[58.17],[6.531],[0.645],[0.083],
  [Mbed TLS],[candidate],[update],[164.96],[220.71],[6.531],[0.645],[0.083],
  [Mbed TLS],[candidate],[cleanup],[140.58],[160.92],[6.531],[0.645],[0.083],
  [OpenSSL],[baseline],[read],[33.83],[80.04],[6.359],[0.558],[0.083],
  [OpenSSL],[baseline],[update],[166.42],[211.29],[6.359],[0.558],[0.083],
  [OpenSSL],[baseline],[cleanup],[141.17],[161.12],[6.359],[0.558],[0.083],
  [OpenSSL],[candidate],[read],[34.67],[59.54],[6.547],[0.645],[0.083],
  [OpenSSL],[candidate],[update],[165.00],[224.33],[6.547],[0.645],[0.083],
  [OpenSSL],[candidate],[cleanup],[140.17],[158.71],[6.547],[0.645],[0.083],
)

#table(columns: 6,
  table.header([*Rows*],[*Provider*],[*Elapsed s*],[*RSS MiB*],[*Source MiB*],[*Peak combined MiB*]),
  [10,000],[Mbed TLS],[8.97],[6.500],[0.536],[1.331],
  [10,000],[OpenSSL],[6.63],[6.438],[0.536],[1.336],
  [100,000],[Mbed TLS],[74.76],[6.594],[4.973],[11.989],
  [100,000],[OpenSSL],[90.38],[6.609],[4.973],[11.991],
)

The offline study samples source and candidate together at 50 ms intervals and has one process trial per size and provider. RSS includes the larger of the seed and rebuild subprocess high-water marks.
