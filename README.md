# LuaPersist

LuaPersist is a transactional record store for Lua 5.4 and 5.5. Define collections, query ordered indexes, observe live results and schedule durable reactions without switching languages. The SDK includes native LPS3 storage, SQLite and LMDB adapters, and portable memory and file providers.

**[LuaPersist 0.4.0 RC1](https://github.com/WinLua/lua-persist/releases/tag/v0.4.0rc1)** freezes the public Lua API for integration testing. It adds atomic bulk writes, resumable jobs, and streamed reactions.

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

### Install 0.4.0 RC1

Clone the tagged source or download the source archive from the [RC1 release](https://github.com/WinLua/lua-persist/releases/tag/v0.4.0rc1). From the tagged checkout, install the Lua modules with LuaRocks.

```sh
git clone --branch v0.4.0rc1 https://github.com/WinLua/lua-persist.git
cd lua-persist
luarocks make lua-persist-0.4.0rc1-1.rockspec
```

Build and link native adapters from the same tag. With the [host prerequisites](https://github.com/WinLua/lua-persist/blob/v0.4.0rc1/platform/qualification.typ) installed, run `make host` and add `./build/host/?.so` to `LUA_CPATH`. If you are upgrading from RC5, back up the store and rebuild native callers against the RC1 headers. See the [RC1 upgrade notes](https://github.com/WinLua/lua-persist/blob/v0.4.0rc1/README.md#upgrading-from-v030rc5).

RC1 has four security profiles. Private provides allowlisted access to encrypted records. Sensitive requires a separately hosted Lua state with a bounded wiping allocator, with a measured increase in runtime and reserved memory. Secret requires a qualified provider and exposes only approved operations on opaque handles. See the [Sensitive benchmark](docs/sensitive-mode.typ) and [Secret provider contract](docs/secret-mode.typ) before choosing a profile.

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
| `make benchmark-compare` | Compare compatible local and published trials before updating |
| `make report` | Compile the current full run or published evidence into an ignored PDF |
| `make update-readme` | Publish validated clean full results locally, then run `make report-check` |

See the [qualification runbook](platform/qualification.typ) for simulator dependencies, optional studies and archive paths. Use `make benchmark` as a shortcut for the full run. Reports appear in `build/reports/`. The Markdown tables, Typst, trial CSV and environment record are versioned. Git history preserves previous published baselines. Never replace a full run with quick results. The older [32-page study](benchmarks/results/matched32-v1/report.typ) and [research archive](benchmarks/results/history/) used different contracts.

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

These tables were measured on the earlier revision listed below. The RC1 measurements above used separate workloads.

The [random-100 study](benchmarks/random100.typ) retained the original cache policy after branch preference slowed the 10k workload.

<!-- benchmark:start -->

Contract v2 · 2026-12-26 · Apple M4 Max · 23d21e7186

Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.

### 100,000 messages

#### Reads, µs

| Path | Single | Random | Last 20 | Phone | 20 IDs |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 3.58 | 3.25 | 9.54 | 5.46 | 7.62 |
| C SQLite | 5.46 | 5.25 | 8.33 | 5.00 | 6.50 |
| Lua SQLite | 5.96 | 5.71 | 14.92 | 5.58 | 7.46 |
| LP SQLite | 7.46 | 7.46 | 44.25 | 11.75 | 41.33 |
| LP LMDB | 3.96 | 3.33 | 38.75 | 7.00 | 37.50 |
| LP Native | 3.04 | 2.83 | 9.58 | 3.96 | 7.54 |
| LP LZ4 | 4.17 | 3.88 | 9.54 | 5.88 | 7.50 |

#### Read groups, µs

| Path | 100 gets | 100 batch | 1k gets | 1k batch |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 372.92 | 352.58 | 1,253.92 | 1,096.46 |
| C SQLite | 526.38 | 104.58 | 4,543.71 | 401.04 |
| Lua SQLite | 567.75 | 146.54 | 4,829.29 | 771.33 |
| LP SQLite | 724.62 | 236.92 | 6,068.46 | 1,312.08 |
| LP LMDB | 314.83 | 165.12 | 3,049.04 | 1,511.58 |
| LP Native | 271.42 | 253.42 | 1,241.12 | 1,114.83 |
| LP LZ4 | 349.00 | 334.42 | 1,255.62 | 1,091.25 |

#### Create, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 196.83 | 324.58 | 1,831.54 | 20,525.75 | 12,526.25 |
| C SQLite | 234.33 | 265.96 | 1,188.96 | 23,980.33 | 11,942.83 |
| Lua SQLite | 208.54 | 231.33 | 1,250.21 | 22,868.88 | 11,653.88 |
| LP SQLite | 282.88 | 564.75 | 2,323.33 | 26,974.00 | 20,612.08 |
| LP LMDB | 188.54 | 329.29 | 1,456.12 | 18,907.88 | 12,643.33 |
| LP Native | 149.46 | 251.42 | 1,278.88 | 15,096.58 | 10,579.00 |
| LP LZ4 | 211.83 | 339.71 | 1,653.33 | 19,661.25 | 13,948.04 |

#### Update, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 185.21 | 334.21 | 1,706.67 | 18,137.88 | 14,060.92 |
| C SQLite | 196.71 | 221.62 | 994.62 | 20,846.54 | 8,964.17 |
| Lua SQLite | 185.83 | 199.00 | 984.46 | 19,054.17 | 8,605.88 |
| LP SQLite | 240.79 | 455.04 | 1,834.42 | 24,616.08 | 17,590.83 |
| LP LMDB | 157.50 | 403.33 | 1,451.00 | 16,375.46 | 13,669.62 |
| LP Native | 137.33 | 304.96 | 1,400.38 | 13,720.04 | 13,009.71 |
| LP LZ4 | 170.54 | 355.88 | 1,769.29 | 16,384.46 | 14,786.75 |

#### Delete, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 214.92 | 330.42 | 1,604.00 | 20,314.96 | 12,381.62 |
| C SQLite | 241.79 | 261.21 | 1,132.00 | 23,722.33 | 11,663.00 |
| Lua SQLite | 209.71 | 258.25 | 1,117.42 | 22,874.54 | 11,211.71 |
| LP SQLite | 263.96 | 416.08 | 2,157.62 | 26,866.67 | 16,907.67 |
| LP LMDB | 213.04 | 271.54 | 1,362.62 | 18,952.58 | 11,419.92 |
| LP Native | 157.04 | 287.04 | 1,320.38 | 17,649.21 | 11,298.21 |
| LP LZ4 | 200.71 | 296.00 | 1,613.79 | 20,098.75 | 12,593.79 |

#### Random single reads, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 3.25 | 6.50 | 8.00 | 66.29 |
| C SQLite | 5.25 | 7.58 | 10.54 | 94.92 |
| Lua SQLite | 5.71 | 8.75 | 11.88 | 112.29 |
| LP SQLite | 7.46 | 9.29 | 13.04 | 49.83 |
| LP LMDB | 3.33 | 4.62 | 10.42 | 72.92 |
| LP Native | 2.83 | 3.46 | 5.96 | 43.12 |
| LP LZ4 | 3.88 | 4.54 | 6.25 | 60.21 |

#### Resources per process

| Path | RSS MiB | Lua KiB | SQL KiB | Tree KiB | Disk MiB |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 7.23 | 1,001.25 | – | 239.05 | 6.48 |
| C SQLite | 3.38 | – | 186.61 | – | 14.75 |
| Lua SQLite | 4.81 | 177.02 | 186.61 | – | 14.75 |
| LP SQLite | 6.48 | 1,058.41 | 159.45 | – | 21.64 |
| LP LMDB | 36.69 | 1,013.29 | – | – | 33.64 |
| LP Native | 5.11 | 1,013.77 | – | 158.11 | 21.45 |
| LP LZ4 | 5.20 | 1,016.54 | – | 174.76 | 7.70 |

Peak allocator components overlap RSS. Disk is final logical size. [Full trial data](benchmarks/results/latest/trials.csv) · [Method](benchmarks/specification.typ) · [Typst](benchmarks/reports/latest.typ)

<!-- benchmark:end -->

## Deployment boundaries

Native persistence assumes one serialized owner. Verify capabilities and commit outcomes before retrying. The encrypted native path protects storage and clears selected native buffers. Returned Lua values can survive database shutdown. Device isolation, storage barriers and physical power-loss behavior require board qualification.

Start with the [development skill](.agents/skills/luapersist-development/SKILL.md) and [requirements](docs/requirements.typ). The legacy 0.1 API is retained for compatibility. Use the current guide for new code.

[BSD 3-Clause](LICENSE)
