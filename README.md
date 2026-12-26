# LuaPersist

LuaPersist is a transactional record store for Lua 5.4 and 5.5. Define collections, query ordered indexes, observe live results and schedule durable reactions without switching languages. The 0.3 RC3 development branch includes native LPS3 storage, SQLite and LMDB adapters, and portable memory and file providers.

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

For installation from a local checkout use `luarocks make lua-persist-0.3.0rc3-1.rockspec`. The rock installs Lua modules and documentation. Native adapters require a separate build. Use `make host` and put `./build/host/?.so` on `LUA_CPATH` for the regular host module. The benchmark's pool module simulates internal memory placement and must stay off production devices.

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

## Latest matched benchmarks

<!-- benchmark:start -->

Contract v2 · 2026-12-26 · Apple M4 Max · ae2474526a

Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.

### 100,000 messages

#### Reads, µs

| Path | Single | Random | Last 20 | Phone | 20 IDs |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 3.67 | 3.42 | 9.79 | 5.67 | 7.75 |
| C SQLite | 5.88 | 5.58 | 8.71 | 5.21 | 7.08 |
| Lua SQLite | 6.38 | 5.88 | 14.96 | 5.58 | 7.50 |
| LP SQLite | 7.92 | 7.67 | 45.00 | 12.00 | 41.54 |
| LP LMDB | 3.83 | 3.42 | 38.62 | 7.04 | 37.75 |
| LP Native | 3.21 | 3.00 | 9.83 | 4.25 | 7.67 |
| LP LZ4 | 4.21 | 4.00 | 9.50 | 6.17 | 7.46 |

#### Read groups, µs

| Path | 100 gets | 100 batch | 1k gets | 1k batch |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 401.96 | 382.58 | 1,300.00 | 1,161.42 |
| C SQLite | 557.00 | 106.33 | 4,642.12 | 407.12 |
| Lua SQLite | 589.00 | 149.33 | 5,127.83 | 777.88 |
| LP SQLite | 755.79 | 240.83 | 6,361.17 | 1,358.04 |
| LP LMDB | 324.38 | 162.75 | 3,133.96 | 1,518.04 |
| LP Native | 286.21 | 265.50 | 1,271.12 | 1,131.21 |
| LP LZ4 | 361.92 | 344.46 | 1,294.58 | 1,141.12 |

#### Create, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 210.12 | 313.17 | 1,662.75 | 20,563.46 | 13,978.96 |
| C SQLite | 228.00 | 277.58 | 1,149.08 | 25,041.42 | 11,991.42 |
| Lua SQLite | 227.79 | 255.00 | 1,234.71 | 23,317.58 | 11,717.71 |
| LP SQLite | 325.92 | 525.42 | 2,345.71 | 28,737.21 | 22,925.12 |
| LP LMDB | 185.83 | 275.75 | 1,243.92 | 19,192.04 | 12,199.92 |
| LP Native | 165.50 | 265.33 | 1,445.08 | 17,949.71 | 11,730.21 |
| LP LZ4 | 232.67 | 321.83 | 1,728.71 | 20,423.46 | 14,555.83 |

#### Update, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 178.29 | 369.38 | 1,693.00 | 18,316.04 | 14,151.50 |
| C SQLite | 191.75 | 204.33 | 930.92 | 20,647.21 | 8,758.67 |
| Lua SQLite | 204.83 | 216.12 | 992.38 | 21,148.83 | 8,726.58 |
| LP SQLite | 271.50 | 496.62 | 1,994.88 | 27,404.38 | 17,999.12 |
| LP LMDB | 153.38 | 303.71 | 1,417.96 | 15,679.04 | 13,750.00 |
| LP Native | 150.46 | 319.71 | 1,557.25 | 15,473.75 | 13,646.04 |
| LP LZ4 | 175.54 | 367.58 | 2,002.62 | 16,789.50 | 14,937.21 |

#### Delete, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 231.58 | 310.83 | 1,506.71 | 20,268.08 | 12,416.71 |
| C SQLite | 224.17 | 257.83 | 1,167.04 | 24,458.29 | 11,543.00 |
| Lua SQLite | 242.79 | 270.12 | 1,135.25 | 22,814.42 | 12,330.33 |
| LP SQLite | 320.21 | 454.79 | 2,215.29 | 27,666.33 | 18,085.46 |
| LP LMDB | 213.75 | 354.33 | 1,263.21 | 18,737.42 | 12,290.75 |
| LP Native | 168.54 | 296.33 | 1,532.04 | 20,208.21 | 13,106.17 |
| LP LZ4 | 196.67 | 316.08 | 1,728.71 | 21,013.00 | 12,759.71 |

#### Random single reads, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 3.42 | 6.71 | 8.83 | 172.75 |
| C SQLite | 5.58 | 6.50 | 7.08 | 74.58 |
| Lua SQLite | 5.88 | 7.46 | 9.92 | 69.25 |
| LP SQLite | 7.67 | 9.33 | 12.96 | 137.38 |
| LP LMDB | 3.42 | 4.50 | 10.00 | 46.96 |
| LP Native | 3.00 | 3.67 | 7.50 | 473.54 |
| LP LZ4 | 4.00 | 4.58 | 7.54 | 1,189.50 |

#### Resources per process

| Path | RSS MiB | Lua KiB | SQL KiB | Tree KiB | Disk MiB |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 7.34 | 1,021.65 | – | 239.05 | 6.48 |
| C SQLite | 3.39 | – | 186.86 | – | 14.75 |
| Lua SQLite | 4.78 | 177.06 | 186.86 | – | 14.75 |
| LP SQLite | 6.48 | 1,068.98 | 159.70 | – | 21.64 |
| LP LMDB | 36.64 | 990.03 | – | – | 33.64 |
| LP Native | 5.19 | 1,067.79 | – | 158.11 | 21.45 |
| LP LZ4 | 5.33 | 1,069.21 | – | 174.76 | 7.70 |

Peak allocator components overlap RSS. Disk is final logical size. [Full trial data](benchmarks/results/latest/trials.csv) · [Method](benchmarks/specification.typ) · [Typst](benchmarks/reports/latest.typ)

<!-- benchmark:end -->

## Deployment boundaries

Native persistence assumes one serialized owner. Verify capabilities and commit outcomes before retrying. The encrypted native path protects storage and clears selected native buffers. Returned Lua values can survive database shutdown. The proposed security profiles are design work. Device isolation, storage barriers and physical power-loss behavior require board qualification.

Start with the [development skill](.agents/skills/luapersist-development/SKILL.md) and [requirements](docs/requirements.typ). The legacy 0.1 API is retained for compatibility. Use the current guide for new code.

[BSD 3-Clause](LICENSE)
