#import "style.typ": *
#show: template.with("Bulk transactions", version:"0.4.0")
= Choosing a commit boundary

Use an ordinary call for all-or-nothing writes. An explicit transaction groups several calls into one commit. The storage provider handles memory pressure without changing the commit boundary. Capacity or I/O failures can still abort a transaction.

```lua
local function importPerson(i, row)
    row.id = i
    row.name = "Person " .. i
end
db:transaction(function()
    people:insertMany(100000, importPerson)
    people:updateMany(people:where("name", "Person 1"), function(person)
        return {name = "First"}
    end)
end)
```

The insert callback receives a cleared, borrowed table and a one-based index. Keep callbacks deterministic and avoid nested writes. The two-argument `insertMany` retains nested writes for RC5 callers with an explicit `notifications.maxChanges` limit. Large standalone inserts using the default limits can reject nested writes. Updates visit primary keys in ascending order. Pass the collection, equality filters or a prefix or range query. Each update callback receives a detached row. Only fields returned in a patch are applied. Return nil to skip. The result counts changes. Ordering, projection, budgets and pagination are unsupported. Function predicates require atomic execution.

== Updating compact records
Return just the fields that change. For example, the callback below preserves other fields even if it has used the input row for local work.

```lua
local changed = people:updateMany(people, function(row)
    if row.visits < 100 then return {visits = row.visits + 1} end
end)
```

This example assumes a declared integer field called `visits`. An independent native scan can patch compact fields directly on integer IDs. The same path can maintain a single uncovered integer index or one compact pair of required integers. Other affected indexes, covered values, counts, watched reactions, float edits and text IDs use general staging. A no-op consumes no change budget.

Use `c:where("id", id)` in either predicate order for a point update. Every other condition must still match. With `c:between("id", low, high)`, seek-capable writers can start at the lower bound and stop at the upper bound. A function predicate retains its original scan and evaluation order. Job progress counts examined candidate rows. Existing checkpoints retain their previous totals and continue strictly after the saved key.

== When partial results are acceptable
```lua
local id = db:newJob()
local count, returnedId = people:insertMany(100000, importPerson, {
    job = id, source = "people-v1", chunkSize = 40,
    onProgress = function(e) print(e.id, e.status, e.completed) end,
    onError = function(e) print(e.id, e.code, e.completed) end
})
```

Run this example on a fresh collection. Use `job=true` to allocate an ID automatically. A reserved ID is an opaque string that the application can save before starting. Both forms require an independent writer. A job inside an explicit transaction fails. A chunk commits its changes and checkpoint together. The optional `chunkSize` sets a fixed number of rows to examine, with a shorter final chunk. Notifications follow each commit. Progress callbacks run after publication. An execution error invokes the optional protected error handler and propagates to the caller. Validate arguments separately since preflight errors can occur before handlers are installed.

After opening the store, call `db:pending(32)` and pass the last ID as the second argument for another page. Check `db:jobStatus(id)`. A failed run may still say `running`. Resubmit the same operation with `job=id`. Use the same schema, filters, input version, total and callback behavior. The store cannot validate Lua code or external input. Avoid sensitive data in source labels and filters because job metadata persists. Any intervening database revision after a chunk, even an unrelated reservation, can cause `PERSIST.STALE`. Reconcile the data before starting over. A matching completed job returns its recorded count. `db:abandon(id)` leaves committed rows intact. Completed and abandoned markers persist.

Jobs support ordinary durable file, native tree, mapped, SQLite and LMDB stores. Memory, custom and restricted profiles cannot run jobs.

== Automatic sizing
Omitting `chunkSize` starts a job with up to 40 rows. Native writers with spilling enabled check dirty-page use after staging each continuing checkpoint. Unwatched updates estimate the next size from the previous chunk, targeting 75% of dirty capacity. A clean chunk can grow the request by at most half. Inserts and watched updates can grow by half when dirty use stays within 85%. Two consecutive spill signals halve the request down to the initial size and delay growth for two clean chunks. Resume starts conservatively again. Larger chunks can increase the time between callbacks and the work to repeat after interruption. Set `chunkSize` explicitly when those boundaries matter.

The automatic ceilings are 2000 examined rows for unwatched updates, 500 for watched updates and 128 for inserts. Change and explicit write limits apply. Paths that keep before-images also respect `residentChanges`. Materialized reactions further limit the request. SQLite, LMDB, portable files and native writers without spilling retain the initial schedule. These limits apply to planned rows. Separate callback mutations can still consume the budget. A wide row, a full store or final publication can still cause a failure. The controller never retries a callback automatically.

== Memory and notifications
Native tree and mapped files accept `memory={base=65536,max=98304}` in open options. These byte values cover 16 through 24 dirty page payloads. Excess buffers return to the allocator at transaction end. Use multiples of 4096. The build limits the maximum. Allow additional space for Lua, indexes, caches, metadata, transformation scratch and the host. Percentage-based reserves require a reliable host memory budget and are unavailable. SQLite and LMDB use their own memory policies. The portable file provider can retain data proportional to store size.

Classic file, mapped, compressed file and supported encrypted file paths can stage unpublished pages. The constrained encrypted pool requires explicit opt-in such as `dirtyPages=32`. Raw flash needs separate qualification. Spilled data can consume writes even on rollback. Progressive commits add flushes and job metadata.

The default change tracker moves original values into transaction-private storage after 128 distinct changes when needed. Set `notifications.maxChanges` for a hard count limit. Legacy reaction item lists default to 256 entries. If both `maxChanges` and `maxWrites` were explicitly raised above 256, their smaller value becomes the default. Use `maxReactionItems` to set an independent bound. Register a durable reaction with `stream=true` and iterate `for change in event:changes() do ... end` inside the callback. Use `event.count` for its size. Bound application allocations as well.

== Host evidence
In the earlier spill and checkpoint study, eight alternating pairs on an Apple M4 Max compared the development snapshot before and after tuning. The encrypted test used LZ4, Mbed TLS AES-256-GCM, 32 dirty slots and 10000 short records with one secondary index. Median atomic inserts fell from 132.3 to 19.3 ms and updates from 55.1 to 21.6 ms. With automatic jobs, inserts fell from 93.8 to 39.0 ms and updates from 95.0 to 26.4 ms. Insert traffic counted by the owner fell from 8260.5 to 106 KiB. Results depend on key order, record size and which index pages stay active. These bytes measure calls to storage. Physical wear depends on the device and its controller.

A subsequent update study kept the same transaction workload. Ten alternating pairs reduced the median for 10000 encrypted atomic updates from 22.1 to 5.2 ms. Automatic jobs fell from 27.7 to 9.8 ms. The owner submitted 66.5 KiB in the atomic case and 284.5 KiB for automatic jobs in both builds. The C control used prepared SQL arithmetic without a Lua callback. Verify timing, heap pressure and device writes with the intended record shape.

Run `make benchmark-transactions-full TX_ARGS="--include-auto --output build/benchmarks/my-study"` to include adaptive jobs. Use `make benchmark-transactions-large` for 10000, 100000 and 1000000 rows. Its resume option skips completed cases with matching provenance. Use a fresh output directory after changing builds. All update seeds use 25 rows per commit so changing `--chunk` leaves the initial layout comparable. Run `make benchmark-flash`, `make benchmark-footprint` and `make benchmark-recovery` separately. Process exits test reopening and committed prefixes. Physical power interruption remains a device test.

== RC1 single-record checks
The candidate skips reaction list allocation and key sorting when a single changed record has no watching rule. Subscriptions still receive collection invalidations. In six balanced host rounds at 100,000 messages, median insert time was 212.1 µs with the candidate and 213.3 µs with RC5. The 10,000-message medians were 211.4 µs and 214.3 µs. The host used Mbed TLS, LZ4 and encrypted LPS3. These development checks are separate from the published benchmark series.

An eight-pair repeat on a busy host showed higher latency, including a 14% median paired increase for inserts. A separate 16-pair check copied the same seeded 100,000-message file before each run. Across 300 individual inserts per run, the median paired CPU change was +0.2% and the median paired change in wall-clock p50 was −1.1%. Read p99 varied between runs. Repeat on the intended device before setting latency budgets.
