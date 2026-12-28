#import "style.typ": *

#show: template.with("Mbed TLS ARM page fetch on Mac", version: "LPS3")

= Decision

The standalone Mac key-file build now selects ARM acceleration when Apple Silicon reports AES and PMULL. At 100,000 rows, Random 100 P50 fell from 812.46 to 283.00 µs, 65% lower, and P95 fell from 897.85 to 356.83 µs. OpenSSL measured 273.58 µs at P50. The software build is the fallback and remains a benchmark control.

The candidate uses the pinned Mbed TLS ARM implementation for AES-GCM. The Apple M4 Max reports AES and PMULL support. Both Mbed TLS builds use their existing per-owner AES-GCM context and the same authenticated LPS3 frame layout, 32-page pool, LZ4, and host nonce source. The third arm uses OpenSSL.

== Encrypted fetch on the same store

Software Mbed TLS seeded one store per population. Fresh processes read the same 40 batches of 100 IDs. Raw fetch starts with pre-encoded keys and decodes the results outside the timed window. SDK calls include validation and Lua row construction. Page loads count native cache misses and can be served from the OS cache.

#table(columns: 7,
  table.header([Rows], [Provider], [Fetch P50 µs], [Fetch P95 µs], [SDK P50 µs], [SDK P95 µs], [Page loads]),
  [10,000], [Mbed TLS software], [705.67], [761.02], [761.56], [878.71], [3,676.0],
  [10,000], [Mbed TLS ARM], [197.48], [214.54], [250.23], [355.85], [3,676.0],
  [10,000], [OpenSSL], [187.90], [213.12], [232.77], [345.21], [3,676.0],
  [100,000], [Mbed TLS software], [871.31], [965.02], [939.63], [1,092.46], [4,042.0],
  [100,000], [Mbed TLS ARM], [259.92], [320.94], [318.25], [470.60], [4,042.0],
  [100,000], [OpenSSL], [251.10], [304.00], [309.98], [484.27], [4,042.0],
)

#pagebreak()

= Matched full CRUD

Each build ran all 30 phases of the existing matched workload at each size, with all six order permutations and checks on affected records after reopening. The measurements shown here are P50 / P95 in microseconds. The CSV includes every read and CRUD phase, including writes of 20 and serial writes of 100.

#table(columns: 4,
  table.header([100,000 rows], [Mbed TLS software], [Mbed TLS ARM], [OpenSSL]),
  [Single get], [8.50 / 22.29], [3.29 / 7.10], [3.33 / 7.17],
  [Last 20], [10.02 / 21.77], [9.77 / 20.85], [9.65 / 25.00],
  [Random 100], [812.46 / 897.85], [283.00 / 356.83], [273.58 / 363.21],
  [Sequential 1,000], [1,185.38 / 1,324.12], [982.48 / 1,110.48], [965.25 / 1,032.56],
  [Create 1], [302.12 / 344.52], [205.90 / 239.50], [213.60 / 247.12],
  [Update 1], [247.71 / 318.71], [181.38 / 231.27], [197.52 / 260.25],
  [Delete 1], [304.04 / 392.69], [222.81 / 269.88], [232.79 / 301.77],
  [Create 100], [1,867.21 / 2,464.56], [1,429.00 / 1,711.60], [1,570.44 / 1,748.62],
  [Update 100], [2,218.75 / 2,506.38], [1,732.98 / 1,935.81], [1,688.67 / 1,991.04],
  [Delete 100], [2,005.88 / 2,381.23], [1,553.23 / 2,039.60], [1,830.62 / 1,975.96],
  [Create 1,000], [16,633.02 / 16,633.02], [13,614.65 / 13,614.65], [13,075.25 / 13,075.25],
  [Update 1,000], [17,005.46 / 17,005.46], [14,501.75 / 14,501.75], [14,680.33 / 14,680.33],
  [Delete 1,000], [16,398.15 / 16,398.15], [12,985.71 / 12,985.71], [12,451.25 / 12,451.25],
)

== Last 20 repeat

The first 10,000-row run showed a 3.1% median paired increase in Last 20 P95. It reversed to a 1.9% decrease on repeat. At 100,000 rows the paired P95 decreased 3.4%. No P50 or P95 phase had a median paired increase that replicated. Disk size and measured peak memory were effectively stable.

#table(columns: 4,
  table.header([Population and pass], [Mbed TLS software], [Mbed TLS ARM], [OpenSSL]),
  [Initial 10k], [9.85 / 19.40], [9.81 / 19.23], [9.73 / 22.23],
  [Repeat 10k], [9.81 / 22.40], [9.62 / 21.71], [9.60 / 28.35],
  [Initial 100k], [10.02 / 21.77], [9.77 / 20.85], [9.65 / 25.00],
)

#pagebreak()

= Memory and disk

RSS is the process peak. Lua and native peak counters overlap RSS. Disk is the final logical file size. The read-only profile used the same file for every provider.

#table(columns: 6,
  table.header([Rows], [Provider], [RSS MiB], [Lua peak KiB], [Native peak KiB], [File MiB]),
  [10,000], [Mbed TLS software], [7.29], [1,073.26], [227.59], [0.70],
  [10,000], [Mbed TLS ARM], [7.30], [1,073.26], [227.59], [0.70],
  [10,000], [OpenSSL], [7.34], [1,086.43], [226.98], [0.70],
  [100,000], [Mbed TLS software], [7.36], [1,082.33], [239.66], [6.48],
  [100,000], [Mbed TLS ARM], [7.34], [1,082.33], [239.66], [6.48],
  [100,000], [OpenSSL], [7.35], [1,090.40], [239.05], [6.48],
)

== Reproduce

On Apple Silicon with AES and PMULL, run `make host`, then `source platform/host/env.sh` and `python3 benchmarks/mbedtls_arm.py` from the SDK root. Repeat the small full workload with `--size base --output build/benchmarks/mbedtls-arm-repeat`. Keep timing jobs sequential. Both runs used modified working trees. The driver and host build script have since changed. The manifests retain the measured digests, with the driver path made relative to the repository.

The raw measurements and environment files are archived in `benchmarks/results/mbedtls-arm/`. The eight-engine report remains the earlier software-Mbed TLS baseline. This study covers the Mac host key-file build. Handset and U5 use their own qualification tracks.
