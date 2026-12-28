#import "style.typ": *

#show: template.with("Host benchmark refresh", version: "LPS3")

= Integer and float records

Host runs used SDK revision `c9e7951a` on Apple M4 Max. Run `make benchmark-types` for a separate paired comparison of LuaPersist record values. The seven-engine comparison uses its existing inbox contract and remains in the generated README and `benchmarks/reports/latest.typ`.

Each trial seeds 10,000 compact records in batches of 25. Both arms use integer IDs and an integer stamp index. The measured value uses signed 32-bit integers or exactly representable quarter-step floats. The runner rotates the five configurations and alternates field type order across seven trials. The workload has no reaction journal. It verifies values and Lua subtypes, reopens after each mutation phase and checks all seeded records before and after timed CRUD. Those checks are outside the timed intervals.

Median per-trial P50 in microseconds. Each cell gives integer / float. The batch reads the same deterministic random 100 IDs in each sample. Writes are separate transactions.

#table(columns: 7,
  [*Configuration*],[*Single get*],[*Latest 20*],[*Batch 100*],[*Insert*],[*Update*],[*Delete*],
  [SDK + SQLite],[7.58 / 9.38],[44.75 / 47.58],[142.38 / 153.62],[304.75 / 489.17],[292.67 / 493.21],[290.96 / 476.17],
  [SDK + LMDB],[2.04 / 1.96],[33.17 / 33.83],[110.50 / 112.46],[137.25 / 122.42],[145.08 / 134.12],[179.88 / 142.83],
  [Native],[1.92 / 1.96],[7.21 / 7.83],[150.88 / 149.71],[118.71 / 140.62],[122.62 / 125.88],[145.62 / 139.50],
  [Native LZ4],[2.62 / 2.62],[7.00 / 7.79],[212.54 / 201.67],[167.71 / 138.29],[143.88 / 124.92],[154.04 / 143.29],
  [Native LZ4 + AES],[3.12 / 3.29],[7.83 / 7.62],[217.62 / 244.17],[141.25 / 140.25],[143.12 / 125.17],[154.67 / 132.08],
)

With encrypted native storage, float reads took longer in every pair. The median paired increase was 6.8% for a single get and 12.6% for a batch of 100. The direction of the write differences varied across pairs. The seeded float store occupied 2,048 more bytes and the measured Lua allocator peak was effectively equal. The large gap between the SQLite write medians varied substantially across pairs, so treat it as a result of this run rather than a stable type cost.

Memory and logical file size are in MiB. RSS and Lua allocator peaks overlap. File sizes exclude auxiliary lock and journal files. The physical size of a compressed store depends on how its payload and page layout compress.

#table(columns: 7,
  [*Configuration*],[*Field*],[*RSS*],[*Lua peak*],[*Seeded file*],[*After update*],[*After delete*],
  [SDK + SQLite],[integer],[5.531],[0.616],[0.621],[0.629],[0.629],
  [SDK + SQLite],[float],[5.500],[0.644],[0.664],[0.672],[0.672],
  [SDK + LMDB],[integer],[4.547],[0.647],[1.109],[1.141],[1.203],
  [SDK + LMDB],[float],[4.562],[0.643],[1.156],[1.172],[1.203],
  [Native],[integer],[4.500],[0.624],[0.613],[0.617],[0.625],
  [Native],[float],[4.484],[0.591],[0.664],[0.668],[0.668],
  [Native LZ4],[integer],[4.547],[0.646],[0.260],[0.264],[0.265],
  [Native LZ4],[float],[4.562],[0.611],[0.270],[0.284],[0.284],
  [Native LZ4 + AES],[integer],[6.625],[0.608],[0.110],[0.110],[0.111],
  [Native LZ4 + AES],[float],[6.609],[0.608],[0.112],[0.114],[0.114],
)

#pagebreak()

= Lifecycle and million-row capacity

Independent encrypted lifecycle medians across seven trials. The Lua column is live memory after a forced collection outside the timed window. A dash means the path did not expose that counter.

#table(columns: 6,
  [*Phase*],[*P50 µs*],[*P95 µs*],[*Lua after GC KiB*],[*Native peak KiB*],[*File MiB*],
  [growth25],[264.12],[345.04],[209.2],[214.9],[0.079],
  [reopen],[233.83],[320.33],[212.4],[116.3],[0.079],
  [cold],[4.67],[5.17],[210.0],[116.3],[0.079],
  [warm],[0.88],[0.96],[210.0],[116.3],[0.079],
  [count],[1135.62],[1245.75],[209.9],[182.7],[0.079],
  [filtered],[842.50],[944.96],[209.9],[182.7],[0.079],
  [range],[8.38],[18.50],[210.0],[182.7],[0.079],
  [rollback],[11.75],[15.25],[210.1],[198.8],[0.079],
  [autocommit],[120.83],[183.46],[210.8],[198.8],[0.073],
  [draft],[124.00],[185.79],[215.5],[198.8],[0.075],
  [observe],[155.50],[195.62],[222.4],[198.8],[0.075],
  [delete10],[208.00],[277.00],[216.2],[214.9],[0.079],
  [compact],[2088.29],[2088.29],[216.1],[214.9],[0.033],
  [authorized],[37.75],[85.50],[-0.0],[—],[—],
  [denied],[1.33],[2.29],[-0.0],[—],[—],
)

The encrypted million-row run verified all 30 phases. The final logical file was 60.251 MiB. Peak RSS was 7.641 MiB and the Lua allocator peak was 1.056 MiB. Single get, latest 20 and batch of 100 took 7.208, 10.000 and 616.500 µs median. This is one process trial.

#pagebreak()

= Security and retirement

Standard and Private use encrypted LPS3 with LZ4. Private point and batch calls return the authorized projection. The Secret fixture exercises an inert provider interface. The raw CSV also includes mutations and the full trial distributions.

#table(columns: 6,
  [*Mode*],[*Operation*],[*P50 µs*],[*P95 µs*],[*RSS MiB*],[*File MiB*],
  [Standard],[point],[2.92],[3.29],[6.594],[0.059],
  [Standard],[projected],[11.46],[17.38],[6.594],[0.059],
  [Standard],[batch100],[244.25],[330.67],[6.594],[0.059],
  [Standard],[ordered20],[46.79],[83.21],[6.594],[0.059],
  [Standard],[reopen],[220.25],[237.00],[6.594],[0.059],
  [Private],[point],[37.42],[56.96],[7.094],[0.059],
  [Private],[projected],[37.33],[57.33],[7.094],[0.059],
  [Private],[batch100],[482.50],[557.42],[7.094],[0.059],
  [Private],[ordered20],[135.83],[221.62],[7.094],[0.059],
  [Private],[deny],[1.46],[1.92],[7.094],[0.059],
  [Private],[reopen],[223.96],[237.46],[7.094],[0.059],
  [Secret],[invoke],[1.08],[1.58],[2.469],[0.000],
  [Secret],[deny],[1.29],[1.54],[2.469],[0.000],
  [Secret],[reopen],[2.88],[7.58],[2.469],[0.000],
)

Sensitive measures both Lua collectors over eight trials each. The test reserves an 8 MiB host arena and reports peak arena occupancy separately from RSS.

#table(columns: 7,
  [*GC*],[*Operation*],[*P50 µs*],[*P95 µs*],[*RSS MiB*],[*Arena peak MiB*],[*File MiB*],
  [Incremental],[open],[8092.73],[8092.73],[14.609],[1.080],[0.029],
  [Incremental],[deny],[0.25],[0.29],[14.609],[1.080],[0.029],
  [Incremental],[point],[88.35],[119.19],[14.609],[1.080],[0.029],
  [Incremental],[update100],[199.67],[264.02],[14.609],[1.080],[0.029],
  [Incremental],[close],[2863.52],[2863.52],[14.609],[1.080],[0.029],
  [Generational],[open],[8384.60],[8384.60],[14.633],[0.627],[0.029],
  [Generational],[deny],[0.25],[0.25],[14.633],[0.627],[0.029],
  [Generational],[point],[113.33],[143.08],[14.633],[0.627],[0.029],
  [Generational],[update100],[294.79],[342.48],[14.633],[0.627],[0.029],
  [Generational],[close],[2914.35],[2914.35],[14.633],[0.627],[0.029],
)

#pagebreak()

= Trusted retirement and offline rebuild

The retirement comparison uses the previous SDK Lua code and the current Lua code on the same native build. Each arm has seven fresh processes. Cleanup includes checked close in the previous arm and trusted retirement in the current one.

#table(columns: 6,
  [*Arm*],[*Read P50 µs*],[*Update P50 µs*],[*Cleanup P50 µs*],[*RSS MiB*],[*File MiB*],
  [baseline],[36.83],[169.17],[155.00],[6.359],[0.083],
  [candidate],[39.58],[172.79],[155.88],[6.562],[0.083],
)

The offline rebuild is a separate single run per size. The source remains frozen while the candidate rebuilds and verifies indexes. The disk meter samples the source and candidate together every 50 ms. RSS covers the larger of the seed and rebuild subprocess peaks.

#table(columns: 6,
  [*Rows*],[*Elapsed s*],[*Source MiB*],[*Peak combined MiB*],[*Extra space MiB*],[*Peak RSS MiB*],
  [10000],[11.22],[0.536],[1.341],[0.805],[6.625],
  [100000],[114.95],[4.973],[11.989],[7.016],[6.781],
)

Raw data, environment records and checksums are in `benchmarks/results/refresh/`. The refresh retains the existing archived experiments at their recorded revisions. All measurements here are host measurements.
