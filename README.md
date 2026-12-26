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
| `make qualify` | Additional platform qualification with the separate handset checkout, NuttX simulator, Arm GCC and sanitizer tools |
| `make benchmark-quick` | Seven engines, 1,000 messages, one smoke round |
| `make benchmark-full` | Seven engines, 10,000 and 100,000 messages, seven rotations, report |
| `make benchmark-scale` | One million messages on encrypted native storage |
| `make benchmark-compare` | Compare compatible local and published trials before updating |
| `make report` | Compile the current full run or published evidence into an ignored PDF |
| `make update-readme` | Publish validated clean full results locally, then run `make report-check` |

Use `make benchmark` as a shortcut for the full run. Reports appear in `build/reports/`. The Markdown tables, Typst, trial CSV and environment record are versioned. Git history preserves previous published baselines. Never replace a full run with quick results. The older [32-page study](benchmarks/results/matched32-v1/report.typ) and [research archive](benchmarks/results/history/) used different contracts.

## Latest matched benchmarks

<!-- benchmark:start -->

Contract v2 · 2026-12-26 · Apple M4 Max · 17b58d5772

Times are medians of trial medians per whole group. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Only LP LZ4 + AES is encrypted. Repeated message bodies favor compression.

### 100,000 messages

#### Reads, µs

| Path | Single | Random | Last 20 | Phone | 20 IDs |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 3.71 | 3.38 | 9.92 | 5.75 | 7.79 |
| C SQLite | 4.75 | 4.04 | 7.33 | 3.75 | 5.38 |
| Lua SQLite | 5.00 | 4.33 | 13.62 | 4.83 | 5.92 |
| LP SQLite | 6.42 | 6.17 | 43.29 | 10.92 | 40.38 |
| LP LMDB | 3.25 | 2.58 | 37.96 | 6.38 | 37.21 |
| LP Native | 3.29 | 2.96 | 9.71 | 4.25 | 7.67 |
| LP LZ4 | 4.25 | 4.00 | 9.75 | 6.25 | 7.62 |


#### Read groups, µs

| Path | 100 gets | 100 batch | 1k gets | 1k batch |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 390.71 | 377.42 | 1,303.79 | 1,152.21 |
| C SQLite | 404.67 | 108.42 | 3,142.08 | 404.75 |
| Lua SQLite | 447.58 | 151.00 | 3,609.71 | 774.62 |
| LP SQLite | 699.75 | 249.08 | 5,775.29 | 1,373.50 |
| LP LMDB | 255.54 | 170.38 | 2,289.62 | 1,555.17 |
| LP Native | 284.04 | 266.79 | 1,272.67 | 1,125.62 |
| LP LZ4 | 361.71 | 337.00 | 1,316.62 | 1,143.12 |


#### Create, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 225.33 | 359.29 | 1,653.67 | 23,275.92 | 13,537.96 |
| C SQLite | 223.67 | 258.42 | 1,219.83 | 23,075.29 | 11,477.46 |
| Lua SQLite | 215.33 | 246.92 | 1,215.83 | 25,227.46 | 12,834.33 |
| LP SQLite | 290.83 | 517.62 | 2,536.42 | 29,371.08 | 22,082.58 |
| LP LMDB | 208.00 | 358.04 | 1,405.67 | 23,869.79 | 15,228.25 |
| LP Native | 157.46 | 249.67 | 1,199.83 | 14,931.04 | 10,358.79 |
| LP LZ4 | 243.88 | 348.75 | 2,124.50 | 26,958.29 | 15,891.58 |


#### Update, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 194.33 | 360.88 | 1,899.42 | 20,759.21 | 14,216.17 |
| C SQLite | 196.79 | 212.46 | 983.58 | 21,091.29 | 9,273.96 |
| Lua SQLite | 210.33 | 230.92 | 982.79 | 24,801.29 | 11,523.21 |
| LP SQLite | 273.12 | 489.50 | 2,111.58 | 26,834.46 | 19,626.88 |
| LP LMDB | 164.83 | 302.67 | 1,502.08 | 20,931.46 | 17,820.38 |
| LP Native | 140.00 | 302.58 | 1,441.54 | 13,958.46 | 12,965.96 |
| LP LZ4 | 193.71 | 367.96 | 2,209.83 | 18,715.50 | 16,197.88 |


#### Delete, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 245.67 | 340.33 | 1,649.04 | 22,130.67 | 12,544.71 |
| C SQLite | 223.17 | 270.42 | 1,257.54 | 23,408.54 | 12,057.00 |
| Lua SQLite | 229.00 | 283.67 | 1,223.29 | 24,306.12 | 12,352.00 |
| LP SQLite | 295.54 | 462.12 | 2,100.54 | 29,162.17 | 18,762.46 |
| LP LMDB | 232.88 | 290.67 | 1,275.62 | 22,930.79 | 12,706.17 |
| LP Native | 154.17 | 276.46 | 1,426.38 | 17,540.21 | 11,575.83 |
| LP LZ4 | 218.50 | 370.00 | 1,892.50 | 24,531.38 | 14,798.54 |


#### Random single reads, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| LP LZ4 + AES | 3.38 | 6.71 | 8.58 | 99.96 |
| C SQLite | 4.04 | 6.08 | 6.75 | 98.75 |
| Lua SQLite | 4.33 | 5.92 | 8.67 | 48.83 |
| LP SQLite | 6.17 | 8.00 | 12.25 | 112.33 |
| LP LMDB | 2.58 | 3.67 | 10.21 | 76.38 |
| LP Native | 2.96 | 3.62 | 6.29 | 126.08 |
| LP LZ4 | 4.00 | 4.88 | 7.83 | 59.96 |


#### Resources per process

| Path | RSS MiB | Lua KiB | SQL KiB | Tree KiB | Disk MiB |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + AES | 7.28 | 1,021.64 | – | 239.05 | 6.48 |
| C SQLite | 3.34 | – | 186.86 | – | 14.75 |
| Lua SQLite | 4.80 | 177.06 | 186.86 | – | 14.75 |
| LP SQLite | 6.38 | 1,068.98 | 159.70 | – | 21.64 |
| LP LMDB | 36.69 | 990.03 | – | – | 33.64 |
| LP Native | 5.19 | 1,067.28 | – | 158.11 | 21.45 |
| LP LZ4 | 5.31 | 1,043.83 | – | 174.76 | 7.70 |


Peak allocator components overlap RSS. Disk is final logical size. [Full trial data](benchmarks/results/latest/trials.csv) · [Method](benchmarks/specification.typ) · [Typst](benchmarks/reports/latest.typ)

<!-- benchmark:end -->

## Deployment boundaries

Native persistence assumes one serialized owner. Verify capabilities and commit outcomes before retrying. The encrypted native path protects storage and clears selected native buffers. Returned Lua values can survive database shutdown. The proposed security profiles are design work. Device isolation, storage barriers and physical power-loss behavior require board qualification.

Start with the [development skill](.agents/skills/luapersist-development/SKILL.md) and [requirements](docs/requirements.typ). The legacy 0.1 API is retained for compatibility. Use the current guide for new code.

[BSD 3-Clause](LICENSE)
