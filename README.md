# LuaPersist 0.8.0

LuaPersist is an embedded transactional record store for Lua 5.4 and 5.5. Use **Persist Query** (PQuery, or **pq** for short) to filter records, join collections and apply a change to every match. Start with an in-memory database or use a file, PTree, SQLite or LMDB.

[Install](#install) · [PQuery manual](benchmarks/pquery-suites/manual.md) · [API reference](docs/api-reference.typ) · [Developer guide](docs/developer.typ) · [Release notes](docs/release-0.8.0.typ)

## Install

From the root of an extracted 0.8.0 source package or a checkout of `v0.8.0`, run these commands.

```sh
luarocks make lua-persist-0.8.0-1.rockspec
lua -e 'local db = require("persist").open(); db:close()'
```

The rock installs the Lua SDK, including the memory and file providers. In a full repository checkout, `make host` builds the optional native adapters. Add `./build/host/?.so` to `LUA_CPATH` and use the same Lua ABI for the build and your application. See the [host prerequisites](platform/qualification.typ). PTree is the native storage engine. Select it with `provider="tree"`.

## Find unread messages from Calgary

Run this example as one Lua script. It uses a disposable memory store. The same query checks contacts and accounts without making a lookup table in application code.

```lua
local persist = require("persist")
local db = persist.open()
local contacts = db:create("contacts")
local accounts = db:create("accounts")
local messages = db:create("messages", {indexes = {"stamp", "contactId"}})

db:transaction(function()
    contacts:insert{id=1, name="Ada", city="Calgary"}
    contacts:insert{id=2, name="Lin", city="Edmonton"}
    accounts:insert{id=7, enabled=true}
    accounts:insert{id=8, enabled=false}
    messages:insert{id=101, contactId=1, accountId=7, unread=true, stamp=10}
    messages:insert{id=102, contactId=1, accountId=8, unread=true, stamp=20}
    messages:insert{id=103, contactId=9, accountId=7, unread=true, stamp=30}
end)

local eligible = messages:where("unread", true)
    :where("contactId", contacts:where("city", "Calgary"))
    :where("accountId", accounts:where("enabled", true))

local latest = eligible:orderByDescending("stamp"):take(20):toArray()
assert(#latest == 1 and latest[1].id == 101)

-- A join can also return the sender's name.
local names = eligible:join(contacts, "contactId")
    :select(function(message, contact)
        return contact.name .. " sent " .. message.id
    end):toArray()
print(names[1])  -- Ada sent 101

-- A missing contact is different from a disabled account.
local orphan = messages:whereNot("contactId", contacts):first()
assert(orphan.id == 103)

-- Query first. Reuse the filter without the display order or limit.
assert(messages:updateMany(eligible, {priority="high"}) == 1)

-- Write first. Nothing changes until execute().
local flagged = messages:updateMany({priority="review"})
    :whereNot("contactId", contacts):execute()
assert(flagged == 1 and messages:get(102).priority == nil)
db:close()
```

On a later open of a persistent store, use `db:collection("messages")` to load its schema. Use `db:create` only when provisioning a collection.

## Choose a PQuery operation

| If you need… | Start with | What you get |
|---|---|---|
| Messages that have a matching contact | `messages:where("contactId", contacts)` | Each qualifying message once |
| Contacts without messages | `contacts:whereNot("id", messages, "contactId")` | One contact per missing match, using the message index |
| Every contact and their messages | `contacts:leftJoin(messages, "id", "contactId")` | One result per pair, with a missing message represented by `nil` |
| Message counts by sender | `messages:countBy("contactId")` | A Lua table keyed by sender ID |
| Senders with no unread messages | `messages:distinct("contactId"):except(messages:where("unread", true):distinct("contactId"))` | A lazy set of IDs. Call `toArray()` to collect them |

**On a phone**, use `page(20, {maxCandidates=128})` on a pageable filter. Follow `next` even when a page has no matches. A result limit alone leaves the number of candidates open. The [PQuery manual](benchmarks/pquery-suites/manual.md) compares 0.7 loops with 0.8 queries and shows both ways to insert, update and delete. Use a trusted Standard handle for multi-collection operations.

## How the backends fit together

![The Lua API delegates to portable memory and file stores, lp_native for PTree, mapped access and SQLite, or lp_lmdb for LMDB.](docs/figures/luapersist-1.svg)

See how a [covering index skips primary reads](docs/figures/luapersist-2.svg) and how [two bulk-write styles share one transaction](docs/figures/luapersist-3.svg).

## LP Tuner

LP Tuner records query patterns and write counts on a trusted Standard handle. It can suggest an index on a related collection. It leaves your schema unchanged. This example creates a disposable database and shows what happens when three identical queries scan five messages each.

```lua
local profile = require("persist.tuner").new()
local db = require("persist").open(nil, {tuner=profile})
local messages = db:create("messages")
for id=1,5 do messages:insert{id=id, unread=id<=2} end
for i=1,3 do assert(#messages:where("unread", true):toArray() == 2) end

local candidate = assert(profile:recommend()[1])
print(candidate.collection, candidate.definition.field) -- messages  unread
print(candidate.visited, candidate.discarded)            -- 15  9
print(candidate.status)                                  -- needs replay
db:close()
```

[How the tuner finds candidates](docs/figures/luapersist-4.svg) · [How a write budget changes the decision](docs/figures/luapersist-5.svg) · [LP Tuner guide](docs/tuner.typ) · [Example HTML report](benchmarks/results/query-advisor/synthetic.html)

## Performance and memory

The following tables preserve the **0.7.0 benchmark baseline**. Bold marks the best available value for each measure. See the [four-suite guide](benchmarks/pquery-suites/README.md) for 0.8.0 reproduction steps and the [release notes](docs/release-0.8.0.typ) for memory limits.

### 100,000 messages on an Apple M4 Max

Median time in **microseconds** for each complete operation. The two native RAM32 builds use LZ4 and AES-256-GCM. The C control uses unencrypted SQLite with prepared statements, a 64 KiB cache target, DELETE journaling and FULL synchronization.

| Operation | Mbed TLS | OpenSSL | SQLite + C |
|---|---:|---:|---:|
| Read one | 3.15 | **3.04** | 5.17 |
| Read newest 20 | 9.85 | 9.75 | **8.62** |
| Read 100 random IDs in a batch | 239.79 | 222.37 | **110.94** |
| Insert one | 190.19 | **186.10** | 224.33 |
| Update one | 171.75 | **165.44** | 197.83 |
| Delete one | 210.40 | **208.94** | 222.27 |
| Insert 100 in four commits | **1,295.29** | 1,387.17 | 1,296.71 |
| Update 100 in four commits | 1,329.94 | 1,398.12 | **982.48** |

The [full run](benchmarks/results/latest) rotates eight engines through eight positions at two sizes. Each result above is the median of eight trial medians. Repeated message bodies favor compression. See [the benchmark contract](benchmarks/specification.typ) for ID schedules and commit boundaries.

### Indexed writes and point updates

This separate test uses five rounds per build and a plain SQLite + C control. The compact compound index uses group and timestamp as its keys, with 64 groups in rotation. The first three rows use Mbed TLS with 32 cache pages and 32 dirty pages. The desktop row uses OpenSSL with 256 cache pages and 128 dirty pages.

| Timed operation | 0.7.0 beta 1 | 0.7.0 | SQLite + C |
|---|---:|---:|---:|
| Update one matching ID in 100,000 rows via `updateMany` | 43.910 ms | **0.140 ms** | 0.276 ms |
| Insert 10,000 rows with a compound index | 77.459 ms | 22.308 ms | **8.323 ms** |
| Change 10,000 compound keys | 149.097 ms | 21.009 ms | **15.851 ms** |
| Change 10,000 compound keys, desktop | 53.378 ms | **10.700 ms** | 21.736 ms |

The ID test uses a group filter followed by ID equality, with no secondary index. The compound tests use one atomic transaction per operation. The [release data](https://github.com/WinLua/lua-persist/releases/download/v0.7.0/lua-persist-0.7.0-indexed.zip) includes the raw timings, manifests and separate write measurements.

### Embedded budgets

The RAM32 configuration reserves **384 KiB for the native pool**. Budget the Lua heap, stacks, cryptography and returned values separately. The large Mbed TLS trial measured 1,060.9 KiB of peak Lua allocation and 7.52 MiB of process RSS on the host. These measurements overlap and include the benchmark workload.

Median **KiB written** by the native Mbed TLS store for 10,000 rows, measured in separate runs.

| Operation | No secondary index | Timestamp | Group and timestamp |
|---|---:|---:|---:|
| Insert | **72.5** | 99.5 | 113.5 |
| Edit a value outside the index | 73.0 | **69.5** | 71.0 |
| Change timestamps | **73.0** | 130.5 | 139.5 |
| Delete | **200.0** | 229.5 | 335.5 |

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

Times are per whole group. Each percentile is the median of that percentile across trials. Single uses dispersed keys. Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. Writes of 100 and 1,000 use commits of 25. Serial commits every row. Mbed TLS and OpenSSL both use AES-256-GCM with LZ4. Mbed TLS is the ratio baseline. Repeated message bodies favor compression. Bold marks the best available value in each column.

### 100,000 messages

#### Reads, µs

| Path | Single | Random | Last 20 | Phone | 20 IDs |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 3.15 | 3.04 | 9.85 | 5.77 | 7.83 |
| LP LZ4 + OpenSSL | 3.04 | 2.96 | 9.75 | 6.04 | 7.81 |
| C SQLite | 5.17 | 5.35 | **8.62** | 4.48 | **6.67** |
| Lua SQLite | 5.62 | 5.79 | 14.77 | 5.02 | 6.94 |
| LP SQLite | 6.94 | 7.15 | 42.38 | 11.98 | 38.94 |
| LP LMDB | 3.31 | 3.25 | 36.40 | 7.04 | 35.62 |
| LP Native | **2.88** | **2.67** | 9.62 | **3.96** | 7.69 |
| LP LZ4 | 3.98 | 3.65 | 9.73 | 5.77 | 7.79 |

#### Read groups, µs

| Path | 100 gets | 100 batch | 1k gets | 1k batch |
|---|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 303.29 | 239.79 | 1,259.69 | 624.21 |
| LP LZ4 + OpenSSL | 292.35 | 222.37 | 1,251.38 | 613.98 |
| C SQLite | 541.42 | **110.94** | 4,667.06 | **402.10** |
| Lua SQLite | 552.12 | 149.69 | 4,677.94 | 787.71 |
| LP SQLite | 753.29 | 219.54 | 6,114.33 | 1,157.56 |
| LP LMDB | 313.58 | 149.48 | 3,008.15 | 1,359.06 |
| LP Native | **258.31** | 191.17 | **1,227.29** | 576.33 |
| LP LZ4 | 344.48 | 274.54 | 1,250.40 | 595.69 |

#### Create, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 190.19 | 249.71 | 1,295.29 | 19,836.21 | 10,811.04 |
| LP LZ4 + OpenSSL | 186.10 | 273.85 | 1,387.17 | 19,625.81 | 10,795.40 |
| C SQLite | 224.33 | 248.85 | 1,296.71 | 23,006.62 | 11,589.23 |
| Lua SQLite | 221.75 | 254.46 | 1,202.62 | 23,005.17 | 12,394.98 |
| LP SQLite | 275.77 | 523.12 | 2,417.15 | 27,433.71 | 21,996.77 |
| LP LMDB | 180.23 | 356.23 | 1,358.15 | 18,060.12 | 12,435.46 |
| LP Native | **156.50** | **213.69** | **1,196.19** | **14,862.65** | **8,632.54** |
| LP LZ4 | 229.21 | 314.96 | 1,584.44 | 20,724.27 | 12,383.29 |

#### Update, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 171.75 | 276.85 | 1,329.94 | 16,979.62 | 10,655.17 |
| LP LZ4 + OpenSSL | 165.44 | 278.90 | 1,398.12 | 16,744.67 | 10,571.71 |
| C SQLite | 197.83 | 221.98 | 982.48 | 21,765.79 | 8,840.19 |
| Lua SQLite | 195.35 | **214.94** | **977.88** | 21,295.60 | **8,823.17** |
| LP SQLite | 248.58 | 421.40 | 1,945.40 | 24,942.23 | 16,031.06 |
| LP LMDB | **142.06** | 280.40 | 1,328.63 | 14,611.44 | 11,120.77 |
| LP Native | 144.94 | 234.06 | 1,202.25 | **13,528.38** | 9,690.60 |
| LP LZ4 | 178.77 | 303.67 | 1,631.48 | 17,375.29 | 11,858.71 |

#### Delete, µs

| Path | Single | 20 | 100 | 100 serial | 1,000 |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 210.40 | 281.52 | 1,312.75 | 19,403.00 | **10,003.54** |
| LP LZ4 + OpenSSL | 208.94 | 272.71 | 1,264.94 | 19,207.27 | 10,359.44 |
| C SQLite | 222.27 | 269.10 | **1,172.21** | 23,189.92 | 12,259.81 |
| Lua SQLite | 216.54 | 260.46 | 1,199.42 | 23,811.71 | 11,725.33 |
| LP SQLite | 272.13 | 477.12 | 2,106.62 | 26,972.00 | 17,990.79 |
| LP LMDB | 210.58 | 353.33 | 1,431.96 | 18,014.21 | 11,524.27 |
| LP Native | **158.90** | **253.90** | 1,265.73 | **17,270.60** | 10,192.88 |
| LP LZ4 | 211.00 | 301.25 | 1,624.12 | 20,401.02 | 11,537.48 |

#### Random single reads, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 3.04 | 3.96 | 7.35 | 56.17 |
| LP LZ4 + OpenSSL | 2.96 | 3.75 | 6.83 | 197.54 |
| C SQLite | 5.35 | 6.46 | 7.71 | 104.67 |
| Lua SQLite | 5.79 | 7.08 | 9.15 | **41.08** |
| LP SQLite | 7.15 | 8.73 | 12.60 | 75.29 |
| LP LMDB | 3.25 | 4.35 | 9.79 | 48.75 |
| LP Native | **2.67** | **3.33** | **6.25** | 45.58 |
| LP LZ4 | 3.65 | 4.52 | 6.96 | 125.79 |

#### Random batches of 100, µs

| Path | P50 | P95 | P99 | Worst |
|---|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 239.79 | 301.62 | 320.46 | 340.67 |
| LP LZ4 + OpenSSL | 222.37 | 285.27 | 318.90 | 336.42 |
| C SQLite | **110.94** | **124.88** | **139.15** | **172.29** |
| Lua SQLite | 149.69 | 161.77 | 172.25 | 192.88 |
| LP SQLite | 219.54 | 297.31 | 308.73 | 367.12 |
| LP LMDB | 149.48 | 224.35 | 244.23 | 268.50 |
| LP Native | 191.17 | 253.19 | 277.69 | 344.83 |
| LP LZ4 | 274.54 | 341.29 | 361.17 | 411.75 |

#### Resources per process

| Path | RSS MiB | Lua KiB | SQL KiB | Tree KiB | Disk MiB |
|---|---:|---:|---:|---:|---:|
| LP LZ4 + Mbed TLS | 7.52 | 1,060.92 | – | 239.85 | **6.48** |
| LP LZ4 + OpenSSL | 7.58 | 1,165.35 | – | 239.25 | **6.48** |
| C SQLite | **3.37** | – | 186.86 | – | 14.75 |
| Lua SQLite | 4.83 | **179.59** | 186.86 | – | 14.75 |
| LP SQLite | 6.48 | 1,116.38 | **159.70** | – | 21.64 |
| LP LMDB | 36.91 | 1,088.11 | – | – | 33.64 |
| LP Native | 5.48 | 1,170.53 | – | **158.48** | 21.45 |
| LP LZ4 | 5.59 | 1,133.24 | – | 175.14 | 7.70 |

Peak allocator components overlap RSS. Disk is final logical size. [Full trial data](benchmarks/results/latest/trials.csv) · [Method](benchmarks/specification.typ) · [Typst](benchmarks/reports/latest.typ)

<!-- benchmark:end -->

</details>

## Offline index maintenance

Use `persist.index` to add, change, drop, or rebuild a secondary index offline. The job resumes from durable checkpoints and can use a second database for workspace. See the [index maintenance guide](docs/index-rebuild.typ) for capacity limits, recovery, and examples.

## Upgrading and deployment

For 0.7 stores, keep the original provider, layout and schema. Replace the complete Lua module tree, including `persist/query/`, and rebuild any native adapters from the matching tag. Existing stores need no format conversion for PQuery. See [what changed in 0.8.0](docs/release-0.8.0.typ).

Upgrade every reader before starting index maintenance on a store. The first maintenance job records a format marker that older SDKs reject. See the [0.6.0 release notes](docs/release-0.6.0.typ).

Existing 0.4 stores keep their data and stored schemas. Replace declarations in reopen paths with `db:collection(name)` and provision new collections with `db:create(name, opts)`. See the [0.5 migration guide](docs/release-0.5.0.typ), including empty legacy declarations and restricted owners.

Private, Sensitive, and Secret have distinct host and storage requirements. See the [security profiles](docs/security04.typ) and [platform qualification guide](platform/qualification.typ) before deploying on a device.

[BSD 3-Clause license](LICENSE)
