#import "style.typ": *

#show: template.with("Standalone host benchmark refresh", version: "LPS3")

= Matched suite and capacity

The clean standalone checkout at `4db6d3d8` ran the 98-process, 2,940-summary matched contract on Apple M4 Max. The generated README table and `benchmarks/reports/latest.typ` hold the seven-engine comparison at 10,000 and 100,000 messages. Both include peak process RSS, allocator counters where available and final logical file size.

This refresh covers the committed SDK. The separately measured OpenSSL page-fetch change and the handset hardware and simulator studies retain their original evidence.

The matched suite was repeated using the Homebrew Python version from the previous published run. The supplemental suites used the system Python launcher. The macrobenchmarks launch native workloads as separate processes. Other host activity, including a separately running simulator, overlapped portions of the measurements. These timings describe the observed host runs.

The maintained standalone runs use verify, benchmark-quick, benchmark-full, benchmark-scale, benchmark-sdk, benchmark-types, benchmark-read-profile, benchmark-crypto-mac and sensitive-profile. The dedicated trusted retirement and offline rebuild workflows run as separate cases. Each individual suite retained its own fixture, counters and timing contract.

The single-process million-message encrypted capacity run closed at 60.171 MiB with 7.656 MiB peak RSS and 1.030 MiB Lua allocator peak. Median single get, latest 20 and random batch of 100 took 7.54, 9.92 and 681.25 µs.

== SDK lifecycle

Medians across seven encrypted runs. Lua heap shown here is live after the forced collection outside each timed phase. Reported allocator components can overlap RSS.

#table(columns: 6,
  [*Phase*],[*P50 µs*],[*P95 µs*],[*Lua after GC KiB*],[*Native peak KiB*],[*File MiB*],
  [growth25],[271.38],[349.83],[209.48],[214.91],[0.075],
  [reopen],[249.58],[352.96],[212.72],[116.34],[0.075],
  [cold],[5.04],[6.33],[210.35],[116.34],[0.075],
  [warm],[0.92],[1.00],[210.31],[116.34],[0.075],
  [count],[1157.96],[1306.79],[210.23],[182.72],[0.075],
  [filtered],[836.96],[962.25],[210.23],[182.72],[0.075],
  [range],[8.38],[30.50],[210.30],[182.72],[0.075],
  [rollback],[11.79],[16.29],[210.37],[198.81],[0.075],
  [autocommit],[125.21],[181.25],[211.10],[198.81],[0.077],
  [draft],[131.71],[194.54],[215.82],[198.81],[0.077],
  [observe],[155.08],[221.42],[222.68],[198.81],[0.075],
  [delete10],[220.21],[285.67],[216.50],[214.91],[0.079],
  [compact],[2180.62],[2180.62],[216.44],[214.91],[0.033],
  [authorized],[37.79],[82.92],[—],[—],[—],
  [denied],[1.33],[1.71],[—],[—],[—],
)

#pagebreak()

= Read profiling

The inbox-only profiling fixture measures batch-of-100 elapsed time on a fresh process per phase. Page loads are counted across the 40 batches. Prekey fetch builds the encoded keys before the timer. Resident decode has the fixture in Lua memory.

#table(columns: 7,
  [*Messages*],[*Phase*],[*P50 µs*],[*P95 µs*],[*Loads*],[*RSS MiB*],[*File MiB*],
  [10000],[api],[254.21],[363.79],[3676.00],[7.109],[0.535],
  [10000],[fetch],[225.46],[255.00],[3676.00],[6.875],[0.535],
  [10000],[prekey_fetch],[201.25],[220.38],[3676.00],[6.844],[0.535],
  [10000],[resident_wrapped],[28.67],[63.96],[0.00],[8.469],[0.535],
  [100000],[api],[355.50],[610.46],[4042.00],[7.109],[4.970],
  [100000],[fetch],[321.21],[400.83],[4042.00],[6.906],[4.970],
  [100000],[prekey_fetch],[282.21],[358.38],[4042.00],[6.922],[4.970],
  [100000],[resident_wrapped],[31.67],[82.42],[0.00],[8.578],[4.970],
)

The independent resident decoder fixture measures batches of 1,000 calls and divides the percentile by 1,000. It has no database file.

#table(columns: 4,
  [*Phase*],[*P50 ns per call*],[*P95 ns per call*],[*RSS MiB*],
  [integer_scalar],[70.92],[88.79],[3.141],
  [float_scalar],[75.75],[88.29],[3.141],
  [integer_record],[145.50],[169.62],[3.141],
  [float_record],[139.46],[170.42],[3.141],
)

#pagebreak()

= Integer and float records

Each pair shows integer / float P50 in microseconds. Five managed configurations each ran seven paired trials at 10,000 records. File sizes exclude auxiliary files.

#table(columns: 7,
  [*Configuration*],[*Get*],[*Latest 20*],[*Batch 100*],[*Create*],[*Update*],[*Delete*],
  [SDK + SQLite],[5.08 / 5.67],[40.83 / 42.25],[130.71 / 130.00],[278.42 / 279.33],[266.12 / 245.08],[284.75 / 259.25],
  [SDK + LMDB],[1.83 / 1.88],[32.54 / 32.83],[98.62 / 100.83],[117.62 / 112.54],[129.54 / 115.83],[163.38 / 124.29],
  [Native],[1.88 / 1.88],[7.17 / 7.79],[140.00 / 136.75],[111.79 / 109.04],[98.04 / 112.75],[118.04 / 112.42],
  [Native LZ4],[2.62 / 2.58],[7.00 / 7.79],[199.00 / 191.54],[129.25 / 130.88],[104.92 / 114.38],[121.17 / 129.17],
  [Native LZ4 + AES],[3.12 / 3.33],[7.83 / 7.71],[212.17 / 235.50],[135.79 / 138.04],[134.12 / 125.21],[136.38 / 127.29],
)

#table(columns: 7,
  [*Configuration*],[*Field*],[*RSS MiB*],[*Lua peak MiB*],[*Seeded MiB*],[*Updated MiB*],[*Final MiB*],
  [SDK + SQLite],[integer],[5.547],[0.605],[0.621],[0.629],[0.629],
  [SDK + SQLite],[float],[5.516],[0.645],[0.664],[0.672],[0.672],
  [SDK + LMDB],[integer],[4.500],[0.648],[1.109],[1.141],[1.203],
  [SDK + LMDB],[float],[4.500],[0.647],[1.156],[1.172],[1.203],
  [Native],[integer],[4.469],[0.620],[0.613],[0.617],[0.625],
  [Native],[float],[4.391],[0.642],[0.664],[0.668],[0.668],
  [Native LZ4],[integer],[4.578],[0.616],[0.260],[0.264],[0.265],
  [Native LZ4],[float],[4.531],[0.624],[0.270],[0.284],[0.284],
  [Native LZ4 + AES],[integer],[6.703],[0.625],[0.110],[0.110],[0.111],
  [Native LZ4 + AES],[float],[6.625],[0.608],[0.112],[0.114],[0.114],
)

#pagebreak()

= Mac crypto and bounded Sensitive mode

Both Mac provider arms run the same LPS3 fixture through opaque key references. Stack is the high-water trace on a colored 256 KiB thread stack.

#table(columns: 4,
  [*Provider*],[*Phase*],[*P50 µs*],[*P95 µs*],
  [openssl],[seed25],[283.33],[383.75],
  [openssl],[get],[3.21],[4.12],
  [openssl],[latest20],[8.71],[18.96],
  [openssl],[many100],[279.25],[408.29],
  [openssl],[create1],[213.33],[285.92],
  [openssl],[update1],[165.83],[213.38],
  [openssl],[delete1],[212.71],[270.62],
  [mbedtls],[seed25],[324.46],[426.83],
  [mbedtls],[get],[9.25],[11.92],
  [mbedtls],[latest20],[8.75],[23.33],
  [mbedtls],[many100],[870.50],[1035.62],
  [mbedtls],[create1],[241.38],[321.75],
  [mbedtls],[update1],[190.62],[229.92],
  [mbedtls],[delete1],[233.46],[279.04],
)

#table(columns: 5,
  [*Provider*],[*RSS MiB*],[*Lua peak MiB*],[*Stack KiB*],[*File KiB*],
  [openssl],[7.172],[0.885],[20.70],[558.0],
  [mbedtls],[5.297],[0.885],[20.70],[558.0],
)

#pagebreak()

== Sensitive host runtime

The bounded arena reservation is 8 MiB for this diagnostic. Eight fresh trials exercise each collector.

#table(columns: 7,
  [*GC*],[*Phase*],[*P50 µs*],[*P95 µs*],[*RSS MiB*],[*Arena peak MiB*],[*File MiB*],
  [Incremental],[open],[9176.71],[9176.71],[14.672],[1.075],[0.029],
  [Incremental],[deny],[0.25],[0.27],[14.672],[1.075],[0.029],
  [Incremental],[point],[94.42],[144.54],[14.672],[1.075],[0.029],
  [Incremental],[update100],[233.33],[360.90],[14.672],[1.075],[0.029],
  [Incremental],[close],[3086.04],[3086.04],[14.672],[1.075],[0.029],
  [Generational],[open],[9411.10],[9411.10],[14.664],[0.632],[0.029],
  [Generational],[deny],[0.25],[0.33],[14.664],[0.632],[0.029],
  [Generational],[point],[125.12],[177.40],[14.664],[0.632],[0.029],
  [Generational],[update100],[332.31],[440.67],[14.664],[0.632],[0.029],
  [Generational],[close],[3241.31],[3241.31],[14.664],[0.632],[0.029],
)

== Trusted retirement and offline rebuild

#table(columns: 7,
  [*Arm*],[*Phase*],[*P50 µs*],[*P95 µs*],[*RSS MiB*],[*Lua peak MiB*],[*File MiB*],
  [baseline],[read],[48.33],[121.88],[6.422],[0.561],[0.083],
  [baseline],[update],[210.75],[303.75],[6.422],[0.561],[0.083],
  [baseline],[cleanup],[166.04],[197.54],[6.422],[0.561],[0.083],
  [candidate],[read],[50.92],[105.88],[6.625],[0.642],[0.083],
  [candidate],[update],[213.04],[298.42],[6.625],[0.642],[0.083],
  [candidate],[cleanup],[168.25],[201.62],[6.625],[0.642],[0.083],
)

#table(columns: 5,
  [*Rows*],[*Elapsed s*],[*RSS MiB*],[*Source MiB*],[*Peak combined MiB*],
  [10000],[8.52],[6.562],[0.536],[1.334],
  [100000],[116.88],[6.797],[4.974],[11.991],
)

The offline study samples the source and candidate together at 50 ms intervals and has one process trial per size. Its RSS includes the larger of the seed and rebuild subprocess high-water marks.

The archived raw host inputs for these supplemental results are under `benchmarks/results/standalone-host/`.
