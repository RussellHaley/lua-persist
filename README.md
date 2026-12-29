# LuaPersist

LuaPersist is an embedded transactional record store for Lua 5.4 and 5.5. It supports indexed queries, change notifications, atomic bulk writes, and resumable jobs. Choose the native engine, SQLite, LMDB, or the portable Lua providers.

[Install 0.6.0](#install) · [API reference](docs/api-reference.typ) · [Developer guide](docs/developer.typ) · [0.6.0 release notes](docs/release-0.6.0.typ)

## Install

```sh
git clone --branch v0.6.0 https://github.com/WinLua/lua-persist.git
cd lua-persist
luarocks make lua-persist-0.6.0-1.rockspec
```

LuaRocks installs the Lua modules. For the native adapters, build from the same tag with `make host` and add `./build/host/?.so` to `LUA_CPATH`. See the [host prerequisites](platform/qualification.typ).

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

## Performance and memory

The table summarizes Apple Silicon host measurements from the 0.4 development and qualification runs.

| Workload | Measured result |
|---|---:|
| 10,000 encrypted atomic updates with LZ4 and Mbed TLS | Median fell from 22.1 ms to 5.2 ms across two 0.4 builds |
| Single inserts into a 100,000-message encrypted store versus RC5 | +0.2% CPU time and −1.1% elapsed p50 in a 16-pair check |
| Sensitive Lua arena | 372 KiB passed the tested workload with both crypto providers and collectors |
| Suggested starting point for Sensitive board tests | 448 KiB Lua arena + 384 KiB fixed RAM32 pool = 832 KiB in reservations |

Read-tail latency varied across host runs. The 832 KiB covers those two reservations. Budget separately for the host, worker stacks, crypto provider and output copies. Measure RAM and latency on the intended board.

[Bulk and single-record measurements](docs/transactions04.typ) · [Sensitive memory measurements](docs/sensitive04.typ)

<details>
<summary>Historical matched benchmark baseline</summary>

These tables apply to the earlier revision identified below. See also the [previous v2 baseline](benchmarks/reports/matched-v2.typ).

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

</details>

## Offline index maintenance

Use `persist.index` to add, change, drop, or rebuild a secondary index offline. The job resumes from durable checkpoints and can use a second database for workspace. See the [index maintenance guide](docs/index-rebuild.typ) for capacity limits, recovery, and examples.

## Upgrading and deployment

Upgrade every reader before starting index maintenance on a store. The first maintenance job records a format marker that older SDKs reject. See the [0.6.0 release notes](docs/release-0.6.0.typ).

Existing 0.4 stores keep their data and stored schemas. Replace declarations in reopen paths with `db:collection(name)` and provision new collections with `db:create(name, opts)`. See the [0.5 migration guide](docs/release-0.5.0.typ), including empty legacy declarations and restricted owners.

Private, Sensitive, and Secret have distinct host and storage requirements. See the [security profiles](docs/security04.typ) and [platform qualification guide](platform/qualification.typ) before deploying on a device.

[BSD 3-Clause license](LICENSE)
