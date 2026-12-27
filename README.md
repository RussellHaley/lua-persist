# LuaPersist

LuaPersist is a transactional record store for Lua 5.4 and 5.5. Define collections, query ordered indexes, observe live results and schedule durable reactions without switching languages. The 0.3 RC4 release candidate includes native LPS3 storage, SQLite and LMDB adapters, and portable memory and file providers.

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

For installation from a local checkout use `luarocks make lua-persist-0.3.0rc4-1.rockspec`. The rock installs Lua modules and documentation. Native adapters require a separate build. Use `make host` and put `./build/host/?.so` on `LUA_CPATH` for the regular host module. The benchmark's pool module simulates internal memory placement and must stay off production devices. For a local checkout of the current development SDK, use `luarocks make lua-persist-scm-1.rockspec`.

The development SDK has four security profiles. Private provides allowlisted access to encrypted records. Sensitive requires a separately hosted Lua state with a bounded wiping allocator, with a measured increase in runtime and reserved memory. Secret requires a qualified provider and exposes only approved operations on opaque handles. See the [Sensitive benchmark](docs/sensitive-mode.typ) and [Secret provider contract](docs/secret-mode.typ) before choosing a profile.

## Verify and measure

The standalone host workflow has been exercised on Apple silicon. It needs Git, Make, Bash, a C compiler, matching Lua interpreter, compiler and development headers, LuaRocks, Python 3.9+, pkg-config, SQLite with hard heap limits, OpenSSL, Zstandard and Typst. The first build fetches pinned LMDB and LZ4 sources under ignored `build/`. Select a Lua installation via `PATH` and `PKG_CONFIG_PATH`. The installed SQLite default VFS differs from the historic handset build.

| Command | Scope |
|---|---|
| `make doctor` | Inspect host dependencies |
| `make test` | Portable memory and file tests, syntax and packaging |
| `make verify` | Six host providers, crash and pool recovery, documentation and report checks |
| `make verify-clean` | Clone local HEAD into a temporary checkout and run host checks, quick CRUD and lifecycle tests |
| `make qualify` | Additional platform qualification with the separate handset checkout, NuttX simulator, Arm GCC and sanitizer tools |
| `make benchmark-quick` | Seven engines, 1,000 messages, one smoke round |
| `make benchmark-full` | Seven engines, 10,000 and 100,000 messages, seven rotations, report |
| `make benchmark-sdk` | Seven encrypted lifecycle runs including cold and warm cache, observers, policy and compaction |
| `make benchmark-scale` | One million messages on encrypted native storage |
| `make benchmark-security` | Standard, Private and inert Secret latency, memory and disk |
| `make sensitive-profile` | Sensitive runtime with incremental and generational GC |
| `make benchmark-types` | Paired integer and float record CRUD, memory and disk |
| `make benchmark-read-profile` | Encrypted random-100 attribution and resident numeric decoding |
| `make benchmark-crypto-mac` | Paired OpenSSL and Mbed TLS LPS3 trials on macOS |
| `make benchmark-crypto-nuttx` | Same encrypted workload through the NuttX handset callback |
| `make benchmark-wolfcrypt` | Paired Mbed TLS and software WolfCrypt on NuttX |
| `make benchmark-compare` | Compare compatible local and published trials before updating |
| `make report` | Compile the current full run or published evidence into an ignored PDF |
| `make update-readme` | Publish validated clean full results locally, then run `make report-check` |

See the [qualification runbook](platform/qualification.typ) for simulator dependencies, optional studies and archive paths. Use `make benchmark` as a shortcut for the full run. Reports appear in `build/reports/`. The Markdown tables, Typst, trial CSV and environment record are versioned. Git history preserves previous published baselines. Never replace a full run with quick results. The older [32-page study](benchmarks/results/matched32-v1/report.typ) and [research archive](benchmarks/results/history/) used different contracts.

Standalone host runs are the active benchmark track. Handset-dependent simulator runs and board qualification are deferred to separate work. The [U5 preflight](docs/u5-board-benchmark.typ) is retained with the board study.

## Latest matched benchmarks

The [NuttX WolfCrypt comparison](docs/wolfcrypt.typ) measured **1.908 ms with Mbed TLS** and **2.233 ms with WolfCrypt 5.5.4** for random batches of 100. Peak heap and final file sizes were close. The report also maps the U5 and N6 hardware AES-GCM paths and records the U5 lab adapter’s cross-build check.

The [crypto provider comparison](docs/crypto-provider.typ) measured random-100 P50 at **0.283 ms with Mac OpenSSL**, **0.883 ms with Mac Mbed TLS**, and **2.035 ms through the NuttX handset callback**. The report includes CRUD, peak memory, live stack watermarks and file size for the same 10,000-row workload.

The [encrypted page-fetch study](docs/page-fetch.typ) measured a **4.4% paired P50 improvement** for random batches of 100 at 100,000 rows on the OpenSSL 3 host. Both arms used the same disk file and had the same median peak RSS at that size.

The [random-100 profile](docs/read-profile.typ) found that one-pass integer key encoding cut encrypted `getMany` P50 by about 4% in paired tests, with unchanged page loads and file size. Resident integer and binary64 full-record decoding both measured about 163 ns per row.

In the paired encrypted-native test on 10,000 records, floats added 6.8% to single-get latency and 12.6% to batch-100 latency. The seeded store used 2 KiB more disk with nearly identical Lua allocator peaks. See the [benchmark refresh](docs/benchmark-refresh.typ) for the full integer and float results and the lifecycle, scale, security and rebuild runs.

The [random-100 study](benchmarks/random100.typ) retained the original cache policy after branch preference slowed the 10k workload.

<!-- benchmark:start -->

Contract v2 · 2026-12-27 · Apple M4 Max · c9e7951a67

Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.

### 100,000 messages

#### Reads, µs

| Path | Single | Random | Last 20 | Phone | 20 IDs |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 3.50 | 3.29 | 9.71 | 6.96 | 7.71 |
| C SQLite | 6.21 | 5.88 | 9.21 | 5.54 | 7.29 |
| Lua SQLite | 6.46 | 6.46 | 15.12 | 5.50 | 8.04 |
| LP SQLite | 8.54 | 8.00 | 46.00 | 12.42 | 42.46 |
| LP LMDB | 4.21 | 3.58 | 38.88 | 7.33 | 38.00 |
| LP Native | 3.21 | 3.00 | 9.75 | 4.21 | 7.62 |
| LP LZ4 | 4.29 | 4.08 | 9.71 | 6.29 | 7.62 |

#### Read groups, µs

| Path | 100 gets | 100 batch | 1k gets | 1k batch |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 333.71 | 300.96 | 1,309.42 | 1,110.50 |
| C SQLite | 576.88 | 112.67 | 4,883.25 | 422.50 |
| Lua SQLite | 632.75 | 155.71 | 5,511.00 | 813.50 |
| LP SQLite | 821.71 | 248.08 | 6,713.17 | 1,335.79 |
| LP LMDB | 340.17 | 185.58 | 3,215.88 | 1,543.96 |
| LP Native | 288.96 | 265.25 | 1,263.42 | 1,086.88 |
| LP LZ4 | 364.38 | 342.21 | 1,314.83 | 1,124.38 |

#### Create, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 216.38 | 314.04 | 1,588.79 | 22,158.58 | 13,292.46 |
| C SQLite | 236.96 | 293.62 | 1,359.12 | 25,757.71 | 13,307.25 |
| Lua SQLite | 227.79 | 273.71 | 1,312.29 | 25,304.08 | 12,662.88 |
| LP SQLite | 293.75 | 513.54 | 2,590.29 | 30,559.12 | 24,064.83 |
| LP LMDB | 203.58 | 292.92 | 1,348.71 | 20,213.29 | 12,024.46 |
| LP Native | 157.96 | 231.79 | 1,261.33 | 15,810.25 | 10,543.25 |
| LP LZ4 | 221.25 | 313.17 | 1,572.42 | 20,101.92 | 13,999.96 |

#### Update, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 185.79 | 339.88 | 1,735.83 | 19,102.58 | 14,567.42 |
| C SQLite | 234.42 | 242.58 | 1,052.79 | 21,165.33 | 9,854.46 |
| Lua SQLite | 220.42 | 230.75 | 962.08 | 23,679.75 | 9,506.33 |
| LP SQLite | 270.79 | 455.67 | 2,211.21 | 27,426.17 | 18,655.92 |
| LP LMDB | 164.29 | 302.79 | 1,512.54 | 16,261.79 | 13,955.83 |
| LP Native | 143.00 | 298.08 | 1,510.33 | 14,077.83 | 13,057.88 |
| LP LZ4 | 171.33 | 344.00 | 1,909.75 | 17,184.88 | 14,820.42 |

#### Delete, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 230.79 | 322.42 | 1,568.88 | 21,425.38 | 12,313.67 |
| C SQLite | 235.92 | 279.46 | 1,373.38 | 24,147.58 | 12,086.92 |
| Lua SQLite | 236.08 | 265.00 | 1,251.08 | 25,216.38 | 12,350.58 |
| LP SQLite | 290.79 | 499.38 | 2,196.25 | 28,398.38 | 18,761.96 |
| LP LMDB | 216.25 | 274.00 | 1,162.83 | 19,406.29 | 11,371.58 |
| LP Native | 158.62 | 263.50 | 1,396.38 | 17,808.67 | 11,587.71 |
| LP LZ4 | 200.54 | 282.04 | 1,565.08 | 20,523.83 | 12,125.96 |

#### Random single reads, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 3.29 | 4.21 | 7.75 | 47.17 |
| C SQLite | 5.88 | 9.33 | 11.04 | 55.58 |
| Lua SQLite | 6.46 | 10.96 | 14.12 | 83.29 |
| LP SQLite | 8.00 | 11.00 | 15.50 | 83.17 |
| LP LMDB | 3.58 | 4.62 | 11.00 | 44.83 |
| LP Native | 3.00 | 3.75 | 7.21 | 84.04 |
| LP LZ4 | 4.08 | 4.83 | 7.54 | 45.29 |

#### Resources per process

| Path | RSS MiB | Lua KiB | SQL KiB | Tree KiB | Disk MiB |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 7.30 | 1,081.08 | – | 239.05 | 6.48 |
| C SQLite | 3.39 | – | 186.86 | – | 14.75 |
| Lua SQLite | 4.78 | 186.63 | 186.86 | – | 14.75 |
| LP SQLite | 6.23 | 795.91 | 159.70 | – | 21.64 |
| LP LMDB | 36.77 | 963.52 | – | – | 33.64 |
| LP Native | 5.19 | 1,080.41 | – | 158.11 | 21.45 |
| LP LZ4 | 5.36 | 1,056.96 | – | 174.76 | 7.70 |

Peak allocator components overlap RSS. Disk is final logical size. [Full trial data](benchmarks/results/latest/trials.csv) · [Method](benchmarks/specification.typ) · [Typst](benchmarks/reports/latest.typ)

<!-- benchmark:end -->

## Deployment boundaries

Native persistence assumes one serialized owner. Verify capabilities and commit outcomes before retrying. The encrypted native path protects storage and clears selected native buffers. Returned Lua values can survive database shutdown. The proposed security profiles are design work. Device isolation, storage barriers and physical power-loss behavior require board qualification.

Start with the [development skill](.agents/skills/luapersist-development/SKILL.md) and [requirements](docs/requirements.typ). The legacy 0.1 API is retained for compatibility. Use the current guide for new code.

[BSD 3-Clause](LICENSE)
