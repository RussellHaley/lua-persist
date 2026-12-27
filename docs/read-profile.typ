#import "style.typ": *
#show: template.with("Random batch read profile", version: "LPS3")

= Encrypted random-100 page access

Run `make benchmark-read-profile` on the host. The storage arm seeds a separate encrypted LPS3 inbox with the 32-page RAM32 configuration, LZ4 and the matched benchmark’s 96-byte body fixture and random ID schedule. It opens a fresh process for each phase, with 40 groups of 100 IDs and seven rotating trials at each size. The fixture stores messages only. The main matched benchmark also stores contacts, jobs and reaction state. Its tables remain in the README.

Validation runs outside the clock. The full API and raw-fetch phases use the same ID sequence. Raw fetch returns encoded values and validates them after timing. The prepacked phase builds keys before timing. The resident phases preload the raw values and time decoding and output table construction. Each phase starts in a separate process, so the differences approximate costs and do not form an additive breakdown. Host scheduling affected tails in the first session.

#table(columns: 4,
  [*Phase*],[*10,000 rows P50 µs*],[*100,000 rows P50 µs*],[*100,000 row page loads, per 40 batches*],
  [Public `getMany`],[357.67],[374.29],[4,042],
  [Build keys and fetch encoded rows],[291.33],[331.83],[4,042],
  [Fetch encoded rows with prepacked keys],[255.08],[290.08],[4,042],
  [Resident decode with revision wrapper],[35.25],[35.00],[0],
  [Resident decode bypassing revision wrapper],[27.92],[27.71],[0],
  [Full API prototype without revision wrapper],[395.00],[411.92],[4,042],
)

At 100,000 rows, the raw fetch loop with prepacked keys took 290 µs of elapsed time per batch on its own, against 374 µs for the full API. The 4,042 loads include encrypted page loads below the cache and can include pages already in the OS file cache. They measure engine cache misses and do not measure physical flash reads. The smaller resident-only decoding improvement did not carry through consistently to the end-to-end wrapper prototype.

= One-pass key encoding

The retained change packs the three-byte collection prefix, integer marker and ordered signed ID in one Lua string. String IDs and classic keys use the usual key encoder. The packed key is identical to the previous key, so no migration is required. Tests cover integer extrema, escaped string IDs, hits, misses, duplicate detached rows, invalid IDs and lookup statistics.

The isolated prototype was faster at 100,000 rows in ten of twelve pairs in both studies. The final comparison exercised the real SDK API, with twelve alternating paired trials at each size and both arms reading the same encrypted file. P50 and P95 are medians of trial percentiles. The paired change takes the median of per-pair P50 percentage changes.

#table(columns: 5,
  [*Rows*],[*P50 µs before / after*],[*P95 µs before / after*],[*Paired P50*],[*Faster pairs*],
  [10,000],[267.19 / 253.96],[407.27 / 372.90],[-4.3%],[12 of 12],
  [100,000],[300.46 / 290.52],[443.79 / 412.88],[-4.0%],[10 of 12],
)

#table(columns: 5,
  [*Rows*],[*RSS MiB before / after*],[*Lua peak MiB before / after*],[*Native peak KiB both*],[*File MiB both*],
  [10,000],[7.05 / 7.08],[1.30 / 1.32],[182.72],[0.536],
  [100,000],[7.11 / 7.10],[1.35 / 1.31],[182.72],[4.972],
)

Page-load and cache-hit counts matched exactly at both sizes. The small allocator and RSS differences vary by size. The key change adds no persistent storage or cache allocation.

= Resident binary64 decode

Both codecs decode the same field count from resident raw payloads. The field under test varies between signed int32 and binary64. The experiment measures one projected scalar or an entire four-field row with the same validation and allocation behavior. Each of seven fresh processes runs four phases in alternating order. Each phase has 100 timed batches of 1,000 calls. Collection runs before the timer and is stopped during each sample. No database is open.

#table(columns: 3,
  [*Output*],[*Integer P50 ns per row*],[*Binary64 P50 ns per row*],
  [One projected field],[83.13],[82.25],
  [Whole record],[163.33],[163.50],
)

Peak RSS was 3.16 MiB and peak Lua allocation was 0.31 MiB across the four phases. There was no database file. The observed decode cost is too small to explain the previous end-to-end float batch gap. Record width can affect the number of rows per page and compression, so the isolated decode result keeps those costs outside the clock. The binary64 format and decoder are retained.

== Evidence and reproduction

The raw trials and source hashes are in `benchmarks/results/read-profile/`. The first attribution and decoder files were recorded before adding the production key-path change. The prototype and reference comparisons can be rerun separately.

```sh
make benchmark-read-profile
python3 benchmarks/read_profile.py getmany --packed-key-study --trials 12
git show c9e7951:persist/init.lua > build/reference-init.lua
python3 benchmarks/read_profile.py getmany --reference-init build/reference-init.lua --trials 12
```

Use distinct output directories with `--output` to retain separate runs. These are focused host results. Their fixtures and timings remain separate from the published seven-engine series.
