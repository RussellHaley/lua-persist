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

The latest release tag is `v0.3.0rc4`. Its rockspec is `lua-persist-0.3.0rc4-1.rockspec`. The next planned security-mode release is `0.4.0`. The rock installs Lua modules and documentation. Native adapters require a separate build. Use `make host` and put `./build/host/?.so` on `LUA_CPATH` for the regular host module. The benchmark's pool module simulates internal memory placement and must stay off production devices. For a local checkout of the current development SDK, use `luarocks make lua-persist-scm-1.rockspec`.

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

The [standalone host refresh](docs/standalone-host-benchmarks.typ) covers million-row capacity, SDK lifecycle, numeric CRUD, Mac crypto providers, read profiling, Sensitive, trusted retirement and offline rebuilds. The matched tables below come from the committed SDK revision recorded in the run metadata.


The [NuttX WolfCrypt comparison](docs/wolfcrypt.typ) measured **1.908 ms with Mbed TLS** and **2.233 ms with WolfCrypt 5.5.4** for random batches of 100. Peak heap and final file sizes were close. The report also maps the U5 and N6 hardware AES-GCM paths and records the U5 lab adapter’s cross-build check.

The [crypto provider comparison](docs/crypto-provider.typ) measured random-100 P50 at **0.283 ms with Mac OpenSSL**, **0.883 ms with Mac Mbed TLS**, and **2.035 ms through the NuttX handset callback**. The report includes CRUD, peak memory, live stack watermarks and file size for the same 10,000-row workload.

The [encrypted page-fetch study](docs/page-fetch.typ) measured a **4.4% paired P50 improvement** for random batches of 100 at 100,000 rows on the OpenSSL 3 host. Both arms used the same disk file and had the same median peak RSS at that size.

The [random-100 profile](docs/read-profile.typ) found that one-pass integer key encoding cut encrypted `getMany` P50 by about 4% in paired tests, with unchanged page loads and file size. Resident integer and binary64 full-record decoding both measured about 163 ns per row.

In the paired encrypted-native test on 10,000 records, floats added 6.8% to single-get latency and 12.6% to batch-100 latency. The seeded store used 2 KiB more disk with nearly identical Lua allocator peaks. See the [benchmark refresh](docs/benchmark-refresh.typ) for the full integer and float results and the lifecycle, scale, security and rebuild runs.

The [random-100 study](benchmarks/random100.typ) retained the original cache policy after branch preference slowed the 10k workload.

<!-- benchmark:start -->

Contract v2 · 2026-12-27 · Apple M4 Max · 4db6d3d8c8

Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.

### 100,000 messages

#### Reads, µs

| Path | Single | Random | Last 20 | Phone | 20 IDs |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 3.42 | 3.25 | 9.62 | 6.29 | 7.71 |
| C SQLite | 5.58 | 5.12 | 8.92 | 4.71 | 6.42 |
| Lua SQLite | 6.38 | 5.96 | 15.71 | 5.75 | 8.00 |
| LP SQLite | 7.25 | 7.71 | 47.88 | 12.04 | 44.29 |
| LP LMDB | 4.04 | 3.42 | 38.33 | 6.88 | 38.00 |
| LP Native | 3.17 | 3.00 | 9.71 | 4.21 | 7.62 |
| LP LZ4 | 4.29 | 4.04 | 9.71 | 6.21 | 7.58 |

#### Read groups, µs

| Path | 100 gets | 100 batch | 1k gets | 1k batch |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 323.75 | 293.38 | 1,322.29 | 995.04 |
| C SQLite | 539.38 | 117.58 | 4,305.71 | 420.67 |
| Lua SQLite | 628.00 | 163.25 | 4,873.42 | 794.88 |
| LP SQLite | 778.46 | 245.92 | 5,562.96 | 1,226.00 |
| LP LMDB | 331.12 | 163.38 | 3,130.88 | 1,365.92 |
| LP Native | 285.79 | 250.29 | 1,280.88 | 929.04 |
| LP LZ4 | 365.17 | 332.21 | 1,297.92 | 961.25 |

#### Create, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 219.54 | 339.12 | 1,544.00 | 23,316.04 | 14,073.08 |
| C SQLite | 239.29 | 288.83 | 1,468.25 | 24,333.83 | 12,888.54 |
| Lua SQLite | 271.83 | 275.96 | 1,536.50 | 28,286.54 | 12,124.46 |
| LP SQLite | 292.04 | 517.46 | 2,459.58 | 30,497.12 | 24,426.08 |
| LP LMDB | 230.96 | 313.33 | 1,401.42 | 22,176.58 | 13,436.46 |
| LP Native | 157.04 | 248.50 | 1,392.67 | 16,144.00 | 11,147.96 |
| LP LZ4 | 245.54 | 353.92 | 1,686.75 | 21,306.88 | 17,769.54 |

#### Update, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 191.79 | 350.21 | 1,779.54 | 19,093.67 | 14,782.92 |
| C SQLite | 230.88 | 242.92 | 1,146.71 | 24,912.17 | 9,969.58 |
| Lua SQLite | 246.96 | 229.33 | 1,162.79 | 24,798.21 | 9,830.83 |
| LP SQLite | 272.92 | 451.67 | 2,128.79 | 27,933.00 | 19,672.54 |
| LP LMDB | 177.67 | 323.42 | 1,736.54 | 16,222.71 | 14,752.12 |
| LP Native | 153.00 | 319.38 | 1,553.88 | 15,308.42 | 13,887.25 |
| LP LZ4 | 201.38 | 356.08 | 2,008.79 | 20,782.42 | 18,448.62 |

#### Delete, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 240.12 | 372.33 | 1,613.21 | 22,105.08 | 12,620.21 |
| C SQLite | 242.42 | 302.62 | 1,454.08 | 23,608.38 | 13,915.00 |
| Lua SQLite | 290.62 | 317.79 | 1,571.75 | 24,493.12 | 12,692.17 |
| LP SQLite | 298.42 | 484.08 | 2,232.62 | 29,182.83 | 20,271.21 |
| LP LMDB | 228.08 | 343.96 | 1,573.67 | 22,219.29 | 12,647.83 |
| LP Native | 179.83 | 277.88 | 1,399.38 | 18,573.25 | 12,257.62 |
| LP LZ4 | 233.62 | 324.46 | 1,825.62 | 24,175.42 | 16,527.21 |

#### Random single reads, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 3.25 | 4.17 | 7.75 | 59.83 |
| C SQLite | 5.12 | 6.58 | 9.71 | 254.29 |
| Lua SQLite | 5.96 | 7.79 | 13.62 | 59.96 |
| LP SQLite | 7.71 | 10.67 | 15.96 | 1,010.58 |
| LP LMDB | 3.42 | 4.62 | 10.54 | 54.04 |
| LP Native | 3.00 | 3.75 | 8.62 | 97.21 |
| LP LZ4 | 4.04 | 5.12 | 7.58 | 51.71 |

#### Resources per process

| Path | RSS MiB | Lua KiB | SQL KiB | Tree KiB | Disk MiB |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 7.42 | 1,086.91 | – | 239.05 | 6.48 |
| C SQLite | 3.36 | – | 186.86 | – | 14.75 |
| Lua SQLite | 4.77 | 186.63 | 186.86 | – | 14.75 |
| LP SQLite | 6.42 | 1,004.81 | 159.70 | – | 21.64 |
| LP LMDB | 36.77 | 1,037.17 | – | – | 33.64 |
| LP Native | 5.27 | 1,079.19 | – | 158.11 | 21.45 |
| LP LZ4 | 5.34 | 1,077.43 | – | 174.76 | 7.70 |

Peak allocator components overlap RSS. Disk is final logical size. [Full trial data](benchmarks/results/latest/trials.csv) · [Method](benchmarks/specification.typ) · [Typst](benchmarks/reports/latest.typ)

<!-- benchmark:end -->

## Deployment boundaries

Native persistence assumes one serialized owner. Verify capabilities and commit outcomes before retrying. The encrypted native path protects storage and clears selected native buffers. Returned Lua values can survive database shutdown. The proposed security profiles are design work. Device isolation, storage barriers and physical power-loss behavior require board qualification.

Start with the [development skill](.agents/skills/luapersist-development/SKILL.md) and [requirements](docs/requirements.typ). The legacy 0.1 API is retained for compatibility. Use the current guide for new code.

[BSD 3-Clause](LICENSE)
