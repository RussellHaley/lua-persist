# LuaPersist

LuaPersist is an embedded transactional record store for Lua 5.4 and 5.5. It supports indexed queries, change notifications, atomic bulk writes, and resumable jobs. Choose PTree, LuaPersist’s native B+ tree storage engine, or use SQLite, LMDB, or the portable Lua providers.

[Install 0.7.0](#install) · [API reference](docs/api-reference.typ) · [Developer guide](docs/developer.typ) · [0.7.0 release notes](docs/release-0.7.0.typ)

## Install

With [WinLua Packages](https://github.com/WinLua/Packages), register the repository once and install the Lua SDK.

```sh
xrepo add-repo winlua https://github.com/WinLua/Packages.git
xrepo install -y "winlua.lua-persist 0.7.0"
xrepo env -b "winlua.lua-persist 0.7.0" lua -e 'assert(require("persist.tuner").queryAdvice)'
```

With LuaRocks, build from the release tag.

```sh
git clone --branch v0.7.0 https://github.com/WinLua/lua-persist.git
cd lua-persist
luarocks make lua-persist-0.7.0-1.rockspec
```

Both packages install Lua modules, including the memory and file providers. For the native adapters, build from the same tag with `make host` and add `./build/host/?.so` to `LUA_CPATH`. See the [host prerequisites](platform/qualification.typ).

Select PTree with `provider = "ptree"` on the current development branch. The `tree` spelling remains supported and is the spelling for the tagged 0.7.0 release. Both names use the same store format.

## Example

```lua
local db = require("persist").open()
local messages = db:create("messages", {indexes = {"stamp"}})

db:transaction(function()
    messages:insert({id = 1, stamp = 123, body = "Hello"})
    messages:insert({id = 2, stamp = 124, body = "World"})
end)

local latest = messages:orderByDescending("stamp"):first()
print(latest.body) -- World
db:close()
```

On a later open, use `db:collection("messages")` to look up the persisted schema. Use `db:create` only when provisioning a collection.

## What changed in 0.7.0

- An unordered query can go straight to the primary key even when another filter comes first. Every filter still applies.
- PTree bulk writes can group changes to compact compound keys within the existing scratch space. The [cache and dirty-page guide](docs/developer.typ) explains how to size a desktop or embedded configuration.
- Use the opt-in [tuner and query advisor](docs/developer.typ) to identify scans and compare index choices against their write costs. See a [sample report](benchmarks/results/query-advisor/synthetic.html).

## Performance and memory

### 100,000 messages on an Apple M4 Max

Median time in **microseconds** for each complete operation. The two PTree RAM32 builds use LZ4 and AES-256-GCM. The C control uses unencrypted SQLite with prepared statements, a 64 KiB cache target, DELETE journaling and FULL synchronization.

| Operation | Mbed TLS | OpenSSL | SQLite + C |
|---|---:|---:|---:|
| Read one | 3.15 | 3.04 | 5.17 |
| Read newest 20 | 9.85 | 9.75 | 8.62 |
| Read 100 random IDs in a batch | 239.79 | 222.37 | 110.94 |
| Insert one | 190.19 | 186.10 | 224.33 |
| Update one | 171.75 | 165.44 | 197.83 |
| Delete one | 210.40 | 208.94 | 222.27 |
| Insert 100 in four commits | 1,295.29 | 1,387.17 | 1,296.71 |
| Update 100 in four commits | 1,329.94 | 1,398.12 | 982.48 |

The [full run](benchmarks/results/latest) rotates eight engines through eight positions at two sizes. Each result above is the median of eight trial medians. Repeated message bodies favor compression. See [the benchmark contract](benchmarks/specification.typ) for ID schedules and commit boundaries.

### Indexed writes and point updates

This separate test uses five rounds per build and a plain SQLite + C control. The compact compound index uses group and timestamp as its keys, with 64 groups in rotation. The first three rows use Mbed TLS with 32 cache pages and 32 dirty pages. The desktop row uses OpenSSL with 256 cache pages and 128 dirty pages.

| Timed operation | 0.7.0 beta 1 | 0.7.0 | SQLite + C |
|---|---:|---:|---:|
| Update one matching ID in 100,000 rows via `updateMany` | 43.910 ms | 0.140 ms | 0.276 ms |
| Insert 10,000 rows with a compound index | 77.459 ms | 22.308 ms | 8.323 ms |
| Change 10,000 compound keys | 149.097 ms | 21.009 ms | 15.851 ms |
| Change 10,000 compound keys, desktop | 53.378 ms | 10.700 ms | 21.736 ms |

The ID test uses a group filter followed by ID equality, with no secondary index. The compound tests use one atomic transaction per operation. The [release data](https://github.com/WinLua/lua-persist/releases/download/v0.7.0/lua-persist-0.7.0-indexed.zip) includes the raw timings, manifests and separate write measurements.

### Embedded budgets

The RAM32 configuration reserves **384 KiB for the native pool**. Budget the Lua heap, stacks, cryptography and returned values separately. The large Mbed TLS trial measured 1,060.9 KiB of peak Lua allocation and 7.52 MiB of process RSS on the host. These measurements overlap and include the benchmark workload.

Median **KiB written** by PTree with Mbed TLS for 10,000 rows, measured in separate runs.

| Operation | No secondary index | Timestamp | Group and timestamp |
|---|---:|---:|---:|
| Insert | 72.5 | 99.5 | 113.5 |
| Edit a value outside the index | 73.0 | 69.5 | 71.0 |
| Change timestamps | 73.0 | 130.5 | 139.5 |
| Delete | 200.0 | 229.5 | 335.5 |

Changing the compound keys wrote 139.5 KiB, down from 291 KiB on beta 1. These are bytes the engine submitted to storage. Flash erase cycles and controller amplification depend on the device. Measure on the target board before sizing RAM or estimating endurance.

<details>
<summary>Historical 0.4 bulk and Sensitive memory measurements</summary>

The table summarizes Apple Silicon host measurements from the 0.4 development and qualification runs.

| Workload | Measured result |
|---|---:|
| 10,000 encrypted atomic updates with LZ4 and Mbed TLS | Median fell from 22.1 ms to 5.2 ms across two 0.4 builds |
| Single inserts into a 100,000-message encrypted store versus RC5 | +0.2% CPU time and −1.1% elapsed p50 in a 16-pair check |
| Sensitive Lua arena | 372 KiB passed the tested workload with both crypto providers and collectors |
| Suggested starting point for Sensitive board tests | 448 KiB Lua arena + 384 KiB fixed RAM32 pool = 832 KiB in reservations |

Read-tail latency varied across host runs. The 832 KiB covers those two reservations. Budget separately for the host, worker stacks, crypto provider and output copies. Measure RAM and latency on the intended board.

[Bulk and single-record measurements](docs/transactions04.typ) · [Sensitive memory measurements](docs/sensitive04.typ)

</details>

<details>
<summary>Full 0.7.0 results for all eight engines</summary>

The earlier [v3 baseline](benchmarks/reports/matched-v3-ae23c1c.typ) and [v2 baseline](benchmarks/reports/matched-v2.typ) remain available. Changes to the SDK and fixture setup start a separate series for 0.7.0.

<!-- benchmark:start -->

Contract v3 · 2026-12-29 · Apple M4 Max · 705dbb64e5

Times are per whole group. Each percentile is the median of that percentile across trials. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Mbed TLS and OpenSSL both use AES-256-GCM with LZ4. Mbed TLS is the ratio baseline. Repeated message bodies favor compression.

### 100,000 messages

#### Reads, µs

| Path | Single | Random | Last 20 | Phone | 20 IDs |
|---|---:|---:|---:|---:|---:|
| PTree + LZ4 + Mbed TLS | 3.15 | 3.04 | 9.85 | 5.77 | 7.83 |
| PTree + LZ4 + OpenSSL | 3.04 | 2.96 | 9.75 | 6.04 | 7.81 |
| C SQLite | 5.17 | 5.35 | 8.62 | 4.48 | 6.67 |
| Lua SQLite | 5.62 | 5.79 | 14.77 | 5.02 | 6.94 |
| LP SQLite | 6.94 | 7.15 | 42.38 | 11.98 | 38.94 |
| LP LMDB | 3.31 | 3.25 | 36.40 | 7.04 | 35.62 |
| PTree | 2.88 | 2.67 | 9.62 | 3.96 | 7.69 |
| PTree + LZ4 | 3.98 | 3.65 | 9.73 | 5.77 | 7.79 |

#### Read groups, µs

| Path | 100 gets | 100 batch | 1k gets | 1k batch |
|---|---:|---:|---:|---:|
| PTree + LZ4 + Mbed TLS | 303.29 | 239.79 | 1,259.69 | 624.21 |
| PTree + LZ4 + OpenSSL | 292.35 | 222.37 | 1,251.38 | 613.98 |
| C SQLite | 541.42 | 110.94 | 4,667.06 | 402.10 |
| Lua SQLite | 552.12 | 149.69 | 4,677.94 | 787.71 |
| LP SQLite | 753.29 | 219.54 | 6,114.33 | 1,157.56 |
| LP LMDB | 313.58 | 149.48 | 3,008.15 | 1,359.06 |
| PTree | 258.31 | 191.17 | 1,227.29 | 576.33 |
| PTree + LZ4 | 344.48 | 274.54 | 1,250.40 | 595.69 |

#### Create, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| PTree + LZ4 + Mbed TLS | 190.19 | 249.71 | 1,295.29 | 19,836.21 | 10,811.04 |
| PTree + LZ4 + OpenSSL | 186.10 | 273.85 | 1,387.17 | 19,625.81 | 10,795.40 |
| C SQLite | 224.33 | 248.85 | 1,296.71 | 23,006.62 | 11,589.23 |
| Lua SQLite | 221.75 | 254.46 | 1,202.62 | 23,005.17 | 12,394.98 |
| LP SQLite | 275.77 | 523.12 | 2,417.15 | 27,433.71 | 21,996.77 |
| LP LMDB | 180.23 | 356.23 | 1,358.15 | 18,060.12 | 12,435.46 |
| PTree | 156.50 | 213.69 | 1,196.19 | 14,862.65 | 8,632.54 |
| PTree + LZ4 | 229.21 | 314.96 | 1,584.44 | 20,724.27 | 12,383.29 |

#### Update, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| PTree + LZ4 + Mbed TLS | 171.75 | 276.85 | 1,329.94 | 16,979.62 | 10,655.17 |
| PTree + LZ4 + OpenSSL | 165.44 | 278.90 | 1,398.12 | 16,744.67 | 10,571.71 |
| C SQLite | 197.83 | 221.98 | 982.48 | 21,765.79 | 8,840.19 |
| Lua SQLite | 195.35 | 214.94 | 977.88 | 21,295.60 | 8,823.17 |
| LP SQLite | 248.58 | 421.40 | 1,945.40 | 24,942.23 | 16,031.06 |
| LP LMDB | 142.06 | 280.40 | 1,328.63 | 14,611.44 | 11,120.77 |
| PTree | 144.94 | 234.06 | 1,202.25 | 13,528.38 | 9,690.60 |
| PTree + LZ4 | 178.77 | 303.67 | 1,631.48 | 17,375.29 | 11,858.71 |

#### Delete, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| PTree + LZ4 + Mbed TLS | 210.40 | 281.52 | 1,312.75 | 19,403.00 | 10,003.54 |
| PTree + LZ4 + OpenSSL | 208.94 | 272.71 | 1,264.94 | 19,207.27 | 10,359.44 |
| C SQLite | 222.27 | 269.10 | 1,172.21 | 23,189.92 | 12,259.81 |
| Lua SQLite | 216.54 | 260.46 | 1,199.42 | 23,811.71 | 11,725.33 |
| LP SQLite | 272.13 | 477.12 | 2,106.62 | 26,972.00 | 17,990.79 |
| LP LMDB | 210.58 | 353.33 | 1,431.96 | 18,014.21 | 11,524.27 |
| PTree | 158.90 | 253.90 | 1,265.73 | 17,270.60 | 10,192.88 |
| PTree + LZ4 | 211.00 | 301.25 | 1,624.12 | 20,401.02 | 11,537.48 |

#### Random single reads, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| PTree + LZ4 + Mbed TLS | 3.04 | 3.96 | 7.35 | 56.17 |
| PTree + LZ4 + OpenSSL | 2.96 | 3.75 | 6.83 | 197.54 |
| C SQLite | 5.35 | 6.46 | 7.71 | 104.67 |
| Lua SQLite | 5.79 | 7.08 | 9.15 | 41.08 |
| LP SQLite | 7.15 | 8.73 | 12.60 | 75.29 |
| LP LMDB | 3.25 | 4.35 | 9.79 | 48.75 |
| PTree | 2.67 | 3.33 | 6.25 | 45.58 |
| PTree + LZ4 | 3.65 | 4.52 | 6.96 | 125.79 |

#### Random batches of 100, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| PTree + LZ4 + Mbed TLS | 239.79 | 301.62 | 320.46 | 340.67 |
| PTree + LZ4 + OpenSSL | 222.37 | 285.27 | 318.90 | 336.42 |
| C SQLite | 110.94 | 124.88 | 139.15 | 172.29 |
| Lua SQLite | 149.69 | 161.77 | 172.25 | 192.88 |
| LP SQLite | 219.54 | 297.31 | 308.73 | 367.12 |
| LP LMDB | 149.48 | 224.35 | 244.23 | 268.50 |
| PTree | 191.17 | 253.19 | 277.69 | 344.83 |
| PTree + LZ4 | 274.54 | 341.29 | 361.17 | 411.75 |

#### Resources per process

| Path | RSS MiB | Lua KiB | SQL KiB | Tree KiB | Disk MiB |
|---|---:|---:|---:|---:|---:|
| PTree + LZ4 + Mbed TLS | 7.52 | 1,060.92 | – | 239.85 | 6.48 |
| PTree + LZ4 + OpenSSL | 7.58 | 1,165.35 | – | 239.25 | 6.48 |
| C SQLite | 3.37 | – | 186.86 | – | 14.75 |
| Lua SQLite | 4.83 | 179.59 | 186.86 | – | 14.75 |
| LP SQLite | 6.48 | 1,116.38 | 159.70 | – | 21.64 |
| LP LMDB | 36.91 | 1,088.11 | – | – | 33.64 |
| PTree | 5.48 | 1,170.53 | – | 158.48 | 21.45 |
| PTree + LZ4 | 5.59 | 1,133.24 | – | 175.14 | 7.70 |

Peak allocator components overlap RSS. Disk is final logical size. [Full trial data](benchmarks/results/latest/trials.csv) · [Method](benchmarks/specification.typ) · [Typst](benchmarks/reports/latest.typ)

<!-- benchmark:end -->

</details>

## Offline index maintenance

Use `persist.index` to add, change, drop, or rebuild a secondary index offline. The job resumes from durable checkpoints and can use a second database for workspace. See the [index maintenance guide](docs/index-rebuild.typ) for capacity limits, recovery, and examples.

## Upgrading and deployment

Upgrade every reader before starting index maintenance on a store. The first maintenance job records a format marker that older SDKs reject. See the [0.6.0 release notes](docs/release-0.6.0.typ).

Existing 0.4 stores keep their data and stored schemas. Replace declarations in reopen paths with `db:collection(name)` and provision new collections with `db:create(name, opts)`. See the [0.5 migration guide](docs/release-0.5.0.typ), including empty legacy declarations and restricted owners.

Private, Sensitive, and Secret have distinct host and storage requirements. See the [security profiles](docs/security04.typ) and [platform qualification guide](platform/qualification.typ) before deploying on a device.

[BSD 3-Clause license](LICENSE)
