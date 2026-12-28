# LuaPersist

**0.4 RC1** freezes the public Lua API for integration testing. Pin `v0.4.0rc1` and build the native modules from the same revision. See [bulk transactions and recovery](docs/transactions04.typ) and the [security profile matrix](docs/security04.typ).

LuaPersist is a transactional record store for Lua 5.4 and 5.5. Define collections, query ordered indexes, observe live results and schedule durable reactions without switching languages. The SDK includes native LPS3 storage, SQLite and LMDB adapters, and portable memory and file providers.

[Developer guide](docs/developer.typ) · [Architecture](docs/architecture.typ) · [Roadmap](docs/roadmap.typ) · [Security review](docs/memory-security-review.typ) · [Experiments](benchmarks/experiments.csv)

## Try it

From the repository root, run `lua spec/sdk/example.lua` for a complete indexed inbox example. The portable core needs only Lua at runtime. This smaller example uses an in-memory database.

```lua
local persist = require("persist")
local db = persist.open(nil, {scope="demo"})
local messages = db:collection("messages", {indexes={"stamp"}})
messages:insert({id=1, stamp=123, body="Hello", read=false})
assert(messages:get(1).body=="Hello")
messages:update(1, {read=true})
local latest = messages:orderByDescending("stamp"):take(20):toTable()
assert(latest[1].read)
messages:delete(1)
assert(messages:get(1)==nil)
db:close()
```

Clone the tag and install the Lua modules from the checkout.

```sh
git clone --branch v0.4.0rc1 https://github.com/WinLua/lua-persist.git
cd lua-persist
luarocks make lua-persist-0.4.0rc1-1.rockspec
```

The [RC1 release](https://github.com/WinLua/lua-persist/releases/tag/v0.4.0rc1) also includes a source archive, a CycloneDX SBOM, and checksums.

The rock installs Lua modules and documentation. Native adapters require a separate build. Use `make host` and put `./build/host/?.so` on `LUA_CPATH` for the regular host module. The benchmark's pool module simulates internal memory placement and must stay off production devices. For a local checkout of the current development SDK, use `luarocks make lua-persist-scm-1.rockspec`.

### Upgrading from v0.3.0rc5

- Back up the store and drain pending work before switching versions. Run `make rc5-roundtrip` with the RC5 tag available to check both directions on shared features. Restore the backup to roll back after adopting 0.4 jobs or streamed reactions. RC5 cannot manage those features.
- Rebuild C integrations using the current headers, especially the Sensitive session descriptor and usage report. The Lua API freeze does not promise a stable C structure layout.
- Ordinary writes remain atomic. To keep both RC5 change limits, pass `notifications={maxChanges=256,maxWrites=256}`. The default now allows larger transactions. Use a bounded reaction list or a durable stream for large changes.
- Handset deployments still require separate qualification of memory placement, storage barriers and key custody.

The SDK has four security profiles. Private provides allowlisted access to encrypted records. Sensitive requires a separately hosted Lua state with a bounded wiping allocator, with a measured increase in runtime and reserved memory. Secret requires a qualified provider and exposes only approved operations on opaque handles. See the [Sensitive benchmark](docs/sensitive-mode.typ) and [Secret provider contract](docs/secret-mode.typ) before choosing a profile.

## Verify and measure

The standalone host workflow has been exercised on Apple silicon. It needs Git, Make, Bash, a C compiler, matching Lua interpreter, compiler and development headers, LuaRocks, Python 3.9+, pkg-config, SQLite with hard heap limits, OpenSSL, Zstandard and Typst. The first build fetches pinned LMDB, LZ4 and Mbed TLS sources under ignored `build/`. Select a Lua installation via `PATH` and `PKG_CONFIG_PATH`. The installed SQLite default VFS differs from the historic handset build.

| Command | Scope |
|---|---|
| `make doctor` | Inspect host dependencies |
| `make test` | Portable memory and file tests, syntax and packaging |
| `make verify` | Six host providers, crash and pool recovery, documentation and report checks |
| `make rc5-roundtrip` | Cross-version data and legacy reaction checks using the local RC5 tag |
| `make verify-clean` | Clone local HEAD into a temporary checkout and run host checks, quick CRUD and lifecycle tests |
| `make qualify` | Additional platform qualification with the separate handset checkout, NuttX simulator, Arm GCC and sanitizer tools |
| `make benchmark-quick` | Eight engines, 1,000 messages, one smoke round |
| `make benchmark-full` | Eight engines, 10,000 and 100,000 messages, eight rotations, report |
| `make benchmark-sdk` | Seven paired encrypted lifecycle trials including cold and warm cache, observers, policy and compaction |
| `make benchmark-scale` | One million messages on encrypted native storage per provider |
| `make benchmark-security` | Paired Standard and Private measurements plus an inert Secret control |
| `make sensitive-profile` | Paired Sensitive runtime with incremental and generational GC |
| `make benchmark-types` | Paired integer and float record CRUD, memory and disk |
| `make benchmark-read-profile` | Encrypted random-100 attribution and resident numeric decoding |
| `make benchmark-crypto-mac` | Paired OpenSSL and Mbed TLS LPS3 trials on macOS |
| `make benchmark-crypto-nuttx` | Same encrypted workload through the NuttX handset callback |
| `make benchmark-wolfcrypt` | Paired Mbed TLS and software WolfCrypt on NuttX |
| `make benchmark-compare` | Compare compatible local and published trials before updating |
| `make report` | Compile the current full run or published evidence into an ignored PDF |
| `make update-readme` | Publish validated clean full results locally, then run `make report-check` |

See the [qualification runbook](platform/qualification.typ) for simulator dependencies, optional studies and archive paths. Use `make benchmark` as a shortcut for the full run. Reports appear in `build/reports/`. The Markdown tables, Typst, trial CSV and environment record are versioned. Git history preserves previous published baselines. Never replace a full run with quick results. The older [32-page study](benchmarks/results/matched32-v1/report.typ) and [research archive](benchmarks/results/history/) used different contracts.

Standalone host runs use Mbed TLS as the encrypted baseline and show OpenSSL alongside it. Both arms use AES-256-GCM and LZ4. Handset-dependent simulator runs and board qualification are deferred to separate work. The [U5 preflight](docs/u5-board-benchmark.typ) is retained with the board study.

## 0.4 RC1 performance and memory

The table summarizes Apple Silicon host measurements from the 0.4 development and qualification runs.

| Workload | Measured result |
|---|---:|
| 10,000 encrypted atomic updates with LZ4 and Mbed TLS | Median fell from 22.1 ms to 5.2 ms across two 0.4 builds |
| Single inserts into a 100,000-message encrypted store versus RC5 | +0.2% CPU time and −1.1% elapsed p50 in a 16-pair check |
| Sensitive Lua arena | 372 KiB passed the tested workload with both crypto providers and collectors |
| Suggested starting point for Sensitive board tests | 448 KiB Lua arena + 384 KiB fixed RAM32 pool = 832 KiB in reservations |

Read-tail latency varied across host runs. The 832 KiB covers those two reservations. Budget separately for the host, worker stacks, crypto provider and output copies. Measure RAM and latency on the intended board.

[Bulk and single-record measurements](https://github.com/WinLua/lua-persist/blob/v0.4.0rc1/docs/transactions04.typ) · [Sensitive memory measurements](https://github.com/WinLua/lua-persist/blob/v0.4.0rc1/docs/sensitive04.typ)

## Historical matched benchmark baseline

These tables cover an earlier revision and a separate workload. The [prior v2 baseline](https://github.com/WinLua/lua-persist/blob/0276a6a02d3567a72721a4b355e1ac6249f8b033/README.md#historical-matched-benchmark-baseline) remains available.

On Apple Silicon Macs with AES and PMULL, the standalone Mbed TLS key-file build now uses ARM acceleration. At 100,000 rows, paired Random 100 P50 fell from **812 to 283 µs**. OpenSSL measured **274 µs**. Peak RSS stayed around **7.35 MiB** and the file around **6.48 MiB**. The eight-engine table below records the earlier software-Mbed TLS baseline. [ARM page-fetch and full CRUD results](docs/mbedtls-arm-page-fetch.typ)


The paired host report covers million-row capacity, SDK lifecycle, numeric CRUD, random-read attribution, Mac crypto, security modes, retirement and offline rebuilds. The matched tables use the clean SDK snapshot recorded in the run metadata. [Paired host report](docs/paired-host-benchmarks.typ) · [Archived OpenSSL-only host report](docs/standalone-host-benchmarks.typ) · [Matched contract v2](benchmarks/reports/matched-v2.typ)


The [NuttX WolfCrypt comparison](docs/wolfcrypt.typ) measured **1.908 ms with Mbed TLS** and **2.233 ms with WolfCrypt 5.5.4** for random batches of 100. Peak heap and final file sizes were close. The report also maps the U5 and N6 hardware AES-GCM paths and records the U5 lab adapter’s cross-build check.

The [crypto provider comparison](docs/crypto-provider.typ) measured random-100 P50 at **0.283 ms with Mac OpenSSL**, **0.883 ms with Mac Mbed TLS**, and **2.035 ms through the NuttX handset callback**. The report includes CRUD, peak memory, live stack watermarks and file size for the same 10,000-row workload.

The [encrypted page-fetch study](docs/page-fetch.typ) measured a **4.4% paired P50 improvement** for random batches of 100 at 100,000 rows on the OpenSSL 3 host. Both arms used the same disk file and had the same median peak RSS at that size.

The [random-100 profile](docs/read-profile.typ) found that one-pass integer key encoding cut encrypted `getMany` P50 by about 4% in paired tests, with unchanged page loads and file size. Resident integer and binary64 full-record decoding both measured about 163 ns per row.

In the paired encrypted-native test on 10,000 records, floats added 6.8% to single-get latency and 12.6% to batch-100 latency. The seeded store used 2 KiB more disk with nearly identical Lua allocator peaks. See the [benchmark refresh](docs/benchmark-refresh.typ) for the full integer and float results and the lifecycle, scale, security and rebuild runs.

The [random-100 study](benchmarks/random100.typ) retained the original cache policy after branch preference slowed the 10k workload.

<!-- benchmark:start -->

Contract v3 · 2026-12-27 · Apple M4 Max · ae23c1c1de

Times are per whole group. Each percentile is the median of that percentile across trials. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Mbed TLS and OpenSSL both use AES-256-GCM with LZ4. Mbed TLS is the ratio baseline. Repeated message bodies favor compression.

### 100,000 messages

#### Reads, µs

| Path | Single | Random | Last 20 | Phone | 20 IDs |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 8.08 | 7.83 | 9.77 | 7.04 | 7.60 |
| LP LZ4 + OpenSSL | 3.31 | 3.10 | 9.73 | 6.10 | 7.60 |
| C SQLite | 4.71 | 4.50 | 7.54 | 5.02 | 5.42 |
| Lua SQLite | 6.06 | 5.92 | 14.94 | 5.31 | 6.79 |
| LP SQLite | 7.75 | 6.71 | 44.67 | 10.67 | 40.27 |
| LP LMDB | 3.83 | 3.04 | 37.94 | 6.65 | 37.23 |
| LP Native | 3.12 | 2.83 | 9.56 | 3.96 | 7.52 |
| LP LZ4 | 4.08 | 3.77 | 9.54 | 5.73 | 7.46 |

#### Read groups, µs

| Path | 100 gets | 100 batch | 1k gets | 1k batch |
|---|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 799.44 | 777.06 | 1,438.52 | 1,133.69 |
| LP LZ4 + OpenSSL | 308.65 | 274.42 | 1,265.02 | 953.81 |
| C SQLite | 490.60 | 108.17 | 3,704.23 | 406.77 |
| Lua SQLite | 543.54 | 153.17 | 4,330.81 | 786.62 |
| LP SQLite | 640.44 | 232.88 | 5,432.27 | 1,210.10 |
| LP LMDB | 270.77 | 152.31 | 2,343.21 | 1,396.25 |
| LP Native | 283.77 | 247.42 | 1,245.90 | 915.83 |
| LP LZ4 | 349.94 | 317.52 | 1,242.46 | 958.38 |

#### Create, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 284.12 | 450.02 | 1,933.38 | 28,436.60 | 16,692.83 |
| LP LZ4 + OpenSSL | 200.94 | 343.56 | 1,695.62 | 19,992.50 | 13,380.98 |
| C SQLite | 241.42 | 264.31 | 1,277.81 | 23,805.60 | 12,291.19 |
| Lua SQLite | 234.10 | 258.50 | 1,351.29 | 23,779.15 | 12,917.88 |
| LP SQLite | 285.56 | 567.71 | 2,313.44 | 28,345.17 | 22,320.50 |
| LP LMDB | 193.15 | 290.79 | 1,245.77 | 17,807.65 | 11,934.29 |
| LP Native | 150.04 | 246.33 | 1,372.50 | 14,479.04 | 10,694.00 |
| LP LZ4 | 217.12 | 348.71 | 1,560.54 | 20,223.27 | 14,665.40 |

#### Update, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 236.27 | 441.12 | 2,185.56 | 24,297.44 | 17,247.17 |
| LP LZ4 + OpenSSL | 179.96 | 343.46 | 1,687.60 | 18,312.48 | 13,865.73 |
| C SQLite | 211.77 | 234.33 | 1,083.96 | 21,962.38 | 9,792.48 |
| Lua SQLite | 222.48 | 209.31 | 1,136.40 | 21,152.21 | 9,639.87 |
| LP SQLite | 267.06 | 430.29 | 2,051.40 | 25,550.50 | 18,391.40 |
| LP LMDB | 152.31 | 346.65 | 1,520.83 | 14,556.44 | 13,608.94 |
| LP Native | 138.71 | 328.10 | 1,515.33 | 13,440.69 | 13,137.69 |
| LP LZ4 | 177.60 | 403.96 | 1,937.96 | 16,899.44 | 15,205.46 |

#### Delete, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 293.21 | 421.46 | 2,015.73 | 28,154.23 | 15,136.44 |
| LP LZ4 + OpenSSL | 222.04 | 347.46 | 1,536.00 | 20,005.17 | 12,356.71 |
| C SQLite | 220.98 | 280.15 | 1,274.31 | 24,033.52 | 12,455.58 |
| Lua SQLite | 220.44 | 281.02 | 1,400.08 | 23,095.12 | 11,959.06 |
| LP SQLite | 283.65 | 440.60 | 2,370.75 | 28,219.02 | 18,188.40 |
| LP LMDB | 222.15 | 299.04 | 1,161.04 | 18,882.67 | 10,743.02 |
| LP Native | 154.00 | 295.87 | 1,327.92 | 17,303.63 | 11,767.19 |
| LP LZ4 | 208.98 | 325.40 | 1,637.33 | 20,921.46 | 13,396.75 |

#### Random single reads, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 7.83 | 10.08 | 21.50 | 79.08 |
| LP LZ4 + OpenSSL | 3.10 | 4.15 | 7.90 | 59.17 |
| C SQLite | 4.50 | 6.50 | 8.88 | 63.71 |
| Lua SQLite | 5.92 | 9.31 | 12.94 | 78.29 |
| LP SQLite | 6.71 | 9.02 | 13.21 | 76.88 |
| LP LMDB | 3.04 | 4.19 | 10.06 | 47.29 |
| LP Native | 2.83 | 3.67 | 6.27 | 50.88 |
| LP LZ4 | 3.77 | 4.92 | 7.42 | 82.50 |

#### Random batches of 100, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 777.06 | 878.35 | 1,121.04 | 1,194.42 |
| LP LZ4 + OpenSSL | 274.42 | 357.15 | 606.17 | 691.83 |
| C SQLite | 108.17 | 124.48 | 132.19 | 217.58 |
| Lua SQLite | 153.17 | 172.12 | 184.62 | 219.54 |
| LP SQLite | 232.88 | 314.17 | 536.73 | 2,111.46 |
| LP LMDB | 152.31 | 235.06 | 579.25 | 612.88 |
| LP Native | 247.42 | 335.40 | 593.75 | 1,805.04 |
| LP LZ4 | 317.52 | 401.46 | 722.98 | 7,761.67 |

#### Resources per process

| Path | RSS MiB | Lua KiB | SQL KiB | Tree KiB | Disk MiB |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 7.30 | 1,085.56 | – | 239.66 | 6.48 |
| LP LZ4 + OpenSSL | 7.33 | 1,082.14 | – | 239.05 | 6.48 |
| C SQLite | 3.38 | – | 186.86 | – | 14.75 |
| Lua SQLite | 4.86 | 178.43 | 186.86 | – | 14.75 |
| LP SQLite | 6.55 | 1,079.21 | 159.70 | – | 21.64 |
| LP LMDB | 36.73 | 1,049.87 | – | – | 33.64 |
| LP Native | 5.30 | 1,074.91 | – | 158.11 | 21.45 |
| LP LZ4 | 5.36 | 1,053.52 | – | 174.77 | 7.70 |

Peak allocator components overlap RSS. Disk is final logical size. [Full trial data](benchmarks/results/latest/trials.csv) · [Method](benchmarks/specification.typ) · [Typst](benchmarks/reports/latest.typ)

<!-- benchmark:end -->

## Deployment boundaries

Native persistence assumes one serialized owner. Verify capabilities and commit outcomes before retrying. The encrypted native path protects storage and clears selected native buffers. Returned Lua values can survive database shutdown. Device isolation, storage barriers and physical power-loss behavior require board qualification.

Start with the [development skill](.agents/skills/luapersist-development/SKILL.md) and [requirements](docs/requirements.typ). The legacy 0.1 API is retained for compatibility. Use the current guide for new code.

[BSD 3-Clause](LICENSE)
