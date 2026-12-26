#import "../docs/style.typ": *

#show: template.with("Random 100 read study",version:"LPS3 / v2")

= Outcome

No optimization was adopted. Branch preference improved the 100k random batch but reduced performance at 10k. The original cache policy remains in place. All measurements use the same host and v2 workload. Each full run contains 98 fresh processes and 2,940 operation summaries.

== Random 100

Times are microseconds per batch. P50 and P95 are medians of trial percentiles. Total is milliseconds for 40 batches. Groups per second use median elapsed time. The published row is a fresh run of the original implementation.

=== 10k messages

#table(columns:5,
[*Run*],[*P50*],[*P95*],[*Total ms*],[*Groups/s*],
[baseline],[235.21],[313.67],[10.22],[3915],
[rejected-wrapper],[245.42],[321.92],[10.48],[3816],
[rejected-native],[241.08],[328.00],[10.36],[3863],
[branch-unrestricted],[258.33],[348.12],[11.10],[3604],
[branch-point],[272.42],[374.96],[11.95],[3347],
[published],[264.33],[348.88],[11.50],[3479],)

=== 100k messages

#table(columns:5,
[*Run*],[*P50*],[*P95*],[*Total ms*],[*Groups/s*],
[baseline],[331.33],[413.33],[13.97],[2863],
[rejected-wrapper],[332.46],[423.21],[14.05],[2846],
[rejected-native],[330.54],[410.71],[14.06],[2845],
[branch-unrestricted],[294.71],[391.83],[12.78],[3129],
[branch-point],[294.71],[385.29],[12.80],[3124],
[published],[352.58],[447.38],[15.06],[2655],)

#pagebreak()

= Regression controls

The table compares the fresh baseline with the final unchanged implementation. Individual runs include host variation. The branch variants above changed cache eviction and affected other operations as well.

== 10k messages

#table(columns:4,
[*Operation*],[*P50 µs before / after*],[*P95 µs before / after*],[*Total ms before / after*],
[get],[2.71 / 2.96],[3.25 / 3.67],[1.49 / 1.59],
[random],[2.67 / 2.96],[3.08 / 3.33],[10.93 / 12.16],
[latest20],[8.54 / 9.79],[16.42 / 19.58],[1.06 / 1.20],
[random100],[251.83 / 283.67],[312.08 / 351.12],[10.60 / 11.91],
[many100],[235.21 / 264.33],[313.67 / 348.88],[10.22 / 11.50],
[many1000],[1025.92 / 1122.17],[1053.92 / 1197.67],[10.27 / 11.16],
[create100],[1096.04 / 1265.50],[1141.50 / 1294.71],[3.25 / 3.83],
[edit100],[1282.62 / 1498.88],[1309.42 / 1561.21],[3.86 / 4.47],
[delete100],[1109.83 / 1366.88],[1135.62 / 1449.04],[3.37 / 4.06],)

== 100k messages

#table(columns:4,
[*Operation*],[*P50 µs before / after*],[*P95 µs before / after*],[*Total ms before / after*],
[get],[3.25 / 3.58],[6.88 / 7.25],[2.19 / 2.34],
[random],[3.00 / 3.25],[6.04 / 6.50],[14.71 / 15.92],
[latest20],[8.62 / 9.54],[16.21 / 18.71],[1.07 / 1.18],
[random100],[345.75 / 372.92],[407.46 / 437.62],[14.19 / 15.26],
[many100],[331.33 / 352.58],[413.33 / 447.38],[13.97 / 15.06],
[many1000],[1054.83 / 1096.46],[1129.33 / 1224.00],[10.62 / 11.02],
[create100],[1489.08 / 1831.54],[1853.21 / 2175.42],[4.76 / 5.54],
[edit100],[1559.83 / 1706.67],[1736.92 / 2055.25],[4.68 / 5.34],
[delete100],[1474.46 / 1604.00],[1834.88 / 2072.33],[4.64 / 5.07],)

#pagebreak()

= Memory and limitations

Process peaks overlap. Lua and native are allocator components. RSS includes runtime and library pages. Bytes are reported per process.

#table(columns:4,
[*Size*],[*Lua bytes*],[*Native peak bytes*],[*RSS bytes*],
[base],[1059805 / 1059805],[232432 / 232432],[7536640 / 7602176],
[large],[1025275 / 1025275],[244792 / 244792],[7520256 / 7585792],)

The full CSV and environment record for each rejected run and the fresh baseline are under `benchmarks/results/random100`. The final run is under `benchmarks/results/latest`. Throughput and percentiles describe this host and fixture. The run does not isolate operating system cache effects or establish a universal speedup.

== Experiments

The wrapper trial bypassed the intermediate compact revision record. The native trial batched exact reads across the Lua binding. Neither improved the large random-100 median meaningfully. The unrestricted branch trial favored cached branches during all page loads. The point trial limited that preference to exact lookups. Both branch trials improved the 100k batch and slowed the 10k batch.

Sampling the baseline showed page loading, LZ4 decompression and authenticated decryption in the lookup path. Focused alternating runs on a preseeded 100k store also tested sorting IDs in Lua and in the native binding. Sorting in Lua took 14.48 ms versus 13.68 ms for 40 groups. The native sorted variant took 12.79 ms versus 13.62 ms for its original control. These warm repeated groups are exploratory and do not replace the full trials.

Run `python3 benchmarks/random100.py` to regenerate this report. Compile with `typst compile --root . benchmarks/random100.typ build/reports/random100.pdf`. See `benchmarks/specification.typ` for the workload.
