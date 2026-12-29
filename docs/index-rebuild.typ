#import "style.typ": *
#show: template.with("Offline secondary index maintenance", version: "0.7.0-beta.1")

= Operate on a secondary index

Drain reactions and bulk jobs, close observer subscriptions, and give a
trusted maintenance process exclusive access to the source and any
workspace. Maintain that exclusivity across reopen and power loss.
Take a backup before changing the catalog. There is one durable maintenance
slot per database.

A journalled owner can maintain an index after draining its queue.
Reopen with `journal = true` (and the usual journal configuration), load
the original ordered, versioned rules, and call `resumeReactions()` before
using the index APIs. Follow the same sequence when resuming a saved
index job after reopen. Maintenance preserves the rule manifest and
requires the reaction queue to be empty. Dispatch is suspended until
the index job finishes.

```lua
local index = require("persist.index")
local request = {
    operation = "change",
    collection = "messages",
    name = "senderTime",
    definition = {fields = {"account", "timestamp"}, compact = true},
    maxGrowthBytes = 8 * 1024 * 1024,
    -- workspace = openScratch, -- A function that opens the workspace.
    onProgress = function(e)
        print(e.status, e.phase, e.built, e.verified)
    end,
    onError = function(e)
        print(e.code, e.certainty, e.resumable)
    end,
}

local state = index.status(db) or index.start(db, request)
while not state.done and not state.paused do
    state = index.step(db, {rows = 20, bytes = 32 * 1024}, request)
end
if state.paused then
    print(state.reason, state.location)
end
assert(db:syncAndClose())
```

Choose `operation = "add"` for a new name or `"change"` for an existing
one. A scalar definition uses `{field = "sender"}` with the same field and
index name. A compact scalar index can include `cover = {"label"}`. A
compound definition uses an ordered list of `fields`. On binary layouts,
`compact = true` selects the compact compound representation.
A scalar or compound definition uses existing fields with supported key
types. `"rebuild"` and `"drop"` take an existing name with no definition.

Add, change, and rebuild verify the exact keys and values against the
primary records and compare cardinality. One source commit installs the
definition and routes together. Change and rebuild keep the old index
available until that commit. Drop removes the route first. Reclamation
continues in bounded steps. Unrelated indexes keep their physical routes
even when a new definition changes the canonical index numbering.

== Workspace and resume

Omitting `workspace` builds directly in the existing database. A workspace
is an empty, exclusively owned native tree or mapped database. Pass an
open workspace handle when the provider supports two concurrent handles.
On RAM32, pass a function that opens the workspace instead. The SDK closes
the source's native handle while the function's workspace handle is in
use, then restores the source handle. The function must open the same
workspace each time. Keep exclusive host ownership of both stores
across these handle changes. Open an encrypted workspace for an encrypted source. The
workspace receives only encoded candidate index entries. Those entries
commit before the source advances its cursor. Replaying a batch after
interruption writes the same keys again. Import scans the workspace in key
order, writes the candidate into the source, then verifies it there. Both
files must have space for an index. Drop does its work in the source.

After interruption, reopen the source and call `status` to find the saved
job. Provide the workspace handle or its opener again if the job uses one.
Call `step` with the desired budgets and callbacks. A pause returns
`paused = true`, a `reason`, and a `location`. Reopen a missing workspace
or free capacity before retrying the saved step. Before publication,
`cancel` schedules candidate cleanup. Continue calling `step` until
`done`, supplying the workspace for its cleanup if the job used one.
After an uncertain write outcome, reopen the affected handle and read
`status` before retrying.

Callbacks are optional and connection-local. Progress reports `started`,
`running`, `paused`, or `completed`. Events include the phase, operation,
job ID, build and verification counts, and publication state. Progress for
completed work arrives after its source checkpoint commits. Errors report
a code, certainty and whether the job is resumable, along with the known
job ID and publication state. A callback exception after final cleanup
reports the completed job with `certainty = "committed"` even though
`status` returns `nil`.
Record observers receive no row events for index maintenance.

== Capacity, RAM and compatibility

Before starting, the SDK scans the source index inputs with bounded RAM
and estimates encoded entries and page overhead. It checks the estimate
and recovery headroom against the provider capacity of each volume.
The estimate is conservative around page packing and fragmentation.

Set `preflight = true` in a native request to run this scan incrementally.
`start` returns a state with `phase = "preflight"`. Call `step` with the
desired row and byte budgets and yield to the scheduler between calls.
Progress includes `scanned` and `estimatedBytes`. Each scan step charges
primary keys and values and the encoded candidate entries against its byte
budget. After the scan and capacity checks, the same job ID enters its
durable build phase, or its publish phase for a drop. A failed capacity
check leaves preflight available for retry with updated growth limits.
The source and workspace receive no writes during the scan. The source
owner holds the maintenance slot and blocks application writes. During
preflight, `cancel` immediately releases the slot. Closing the owner
discards the scan progress. A reopened owner can resume once the durable
job exists.

The native file allocator enforces the lower of its configured ceiling
and the optional `maxGrowthBytes` ceiling measured from the initial file
size. Use `workspaceMaxGrowthBytes` for the same limit on a workspace.
Fixed partitions use their provisioned capacity and reusable space; their
physical extent is fixed. On supported host filesystems the checks also
use the available filesystem space. Other hosts must provision that
space before maintenance. An unexpected storage error can require reopening to reconcile
commit status. On a definite allocation limit, `step` pauses with its
previous durable cursor. Explicit limits can be changed on a resumed step.
File growth and the volume of writes are separate measures.

`budget.rows` defaults to 20 and permits 1–65,536. `budget.bytes`
defaults to 32 KiB and permits 1 byte–64 MiB. These bound the work per
checkpoint, including encoded inputs and outputs and an allowance for
sorted entries. The scanner decodes a single primary record at a time.
The Lua runtime, one provider result, native cache and allocation overhead
are separate costs. On a definite dirty-limit abort, a standalone step
retries with fewer rows. Use `mode = "sorted"` to sort each bounded build
batch. The default is direct insertion.

Set `adaptive = true` in a native request to adjust the row target between
durable checkpoints using the provider's dirty-page and spill feedback.
Each phase starts at up to 20 rows. After a full checkpoint the target
can grow by half. A spill or dirty use above 85% caps the next step at two
rows per dirty slot, within the requested limits. Repeated halving after
successful spills increased metadata writes in the encrypted rebuild
trial. Without a feedback sample the controller retains its target. The row maximum is the explicit `budget.rows`, or 512 when
omitted. `budget.bytes` continues to cap each checkpoint. A step reports
its chosen `rowLimit`. Reapply `adaptive = true` in step options after
reopening.

Add, change, drop, and capacity-limited or workspace rebuilds use the native
tree or mapped provider. The existing in-place rebuild on SQLite and LMDB
remains available. Reapply native encryption settings and trusted key
references when opening a source or workspace. The host tests use temporary
key files. Restricted Private and Sensitive clients use their usual query
and mutation APIs. Deploy updated trusted declarations after index schema
changes where the host supplies a frozen collection schema.

The source records an extended format when maintenance starts. Upgrade
all SDK readers before using it. The existing `persist.index_rebuild`
spelling and legacy rebuild checkpoints remain readable by this SDK.
Primary layout changes and complete storage relocation use separate
verified generation maintenance.

= Inspect and check an installed index

On a trusted Standard owner, `index.list(db, collection)` returns a
detached array sorted by name. Each definition includes its name, fields,
compact flag and optional covering fields. Listing is available on all six
stock providers. The read-only check is available on tree, mapped, SQLite
and LMDB.

```lua
local index = require("persist.index")
local checkpoint
repeat
    local report
    report, checkpoint = index.check(db, {
        collection = "messages", name = "senderTime",
        storeId = "messages-generation-1",
    }, {rows = 20, bytes = 32 * 1024}, checkpoint)
    if report.done then
        print(report.ok, report.missing, report.unexpected, report.wrongValue)
    end
until checkpoint == nil
```

Keep exclusive host ownership for the entire check. Each step checks a
stable revision. Resume against the same database generation and preserve
the opaque checkpoint as trusted caller-owned state. An optional
`storeId` is a nonempty string of at most 128 bytes. Supply the same stable,
unique generation identifier in every step to resume after reopen. When
omitted, the checkpoint is valid only on the open owner that created it.
A changed identifier, provider, revision, schema, target or active route
invalidates the checkpoint with `PERSIST.INDEX_CHECK_STALE`. A journalled
owner must resume and drain reactions before running the check.
Checkpoints contain an encoded key and schema metadata. Keep them under
the same protection as the database.

The row budget counts visited primary or secondary entries. The byte budget
charges visited entries, independently encoded expected keys and values,
and values returned by lookups. SDK metadata, cache overhead and boundary
look-ahead have separate costs. A smallest work unit that cannot fit raises
`PERSIST.OVERSIZED`. Increase the budget before retrying if appropriate.

Each report includes `done`, the current step's `rows` and `bytes`, and
cumulative `primaryRows`, `indexEntries`, `missing` and `wrongValue`.
The final report adds `ok` and `unexpected`. Unexpected entries include
orphan and incorrect keys. An unreadable primary record or storage error
stops the check. If the check confirms index discrepancies, preserve a
backup, use the offline rebuild process above, and check again.

= Existing encrypted rebuild benchmark

These measurements cover the earlier index-only repair path. Run `make benchmark-index-rebuild` on an idle host. The driver seeds one
encrypted store, restores the same image per arm, alternates the order,
times open through verified publication and cleanup, and reopens before
checking the result. File copies and initial seeding are outside the timer.
Sorted mode orders only the current batch. The simulated NOR workload
models a 512-byte encrypted partition with 4 KiB erase and program blocks
and synchronous read-modify-write per request. Host timing for the model
measures CPU work. Device wear and board downtime need measurements on the
target driver and flash.

== Measurements

Arm64 macOS host, Lua 5.5.1 and encrypted LPS3 with AES-256-GCM and
LZ4. The RAM32 file used Mbed TLS with a 32-page cache. The simulated
partition used the RAM32 OpenSSL host build. PC used OpenSSL with a
256-page cache and a 64-page dirty limit. All workloads rebuilt one
covering integer index. Values in the table are medians of three matched
trials, except the million-row exploratory run with one pair. MB and GB
are decimal.

#table(columns:(1.45fr,0.6fr,0.95fr,0.95fr,1fr,1fr),inset:4pt,
  [Profile], [Rows per step], [Cutover direct / sorted], [Downtime direct / sorted],
  [Engine bytes direct / sorted], [Simulated programmed bytes direct / sorted],
  [RAM32 file, 10k], [20], [0.548 / 0.575 s], [0.695 / 0.722 s], [25.37 / 24.80 MB], [—],
  [Simulated NOR, 10k], [20], [0.235 / 0.253 s], [0.279 / 0.297 s], [25.40 / 24.82 MB], [112.26 / 110.41 MB],
  [Simulated NOR, 10k], [32 upper limit], [0.310 / 0.368 s], [0.340 / 0.398 s], [22.10 / 22.06 MB], [94.54 / 93.77 MB],
  [PC file, 100k], [64], [3.666 / 3.925 s], [4.115 / 4.371 s], [196.82 / 195.40 MB], [—],
  [PC file, 1M], [256], [51.01 / 51.72 s], [53.33 / 53.75 s], [2.69 / 2.31 GB], [—],
)

The 20-row simulated NOR runs recorded 27,357 / 26,905 erases for
direct / sorted. With a 32-row upper bound and dirty-limit backoff, the
medians were 23,032 / 22,839. For direct insertion this reduced simulated
programmed bytes by about 16% and increased host-side model time by
about 22%. The change from roughly 1,504 to 1,190 commits also reduced
engine syncs from 3,008 to 2,380. The fixture's uncoalesced flash
translation gives each touched 4 KiB block its own program cost.

In the RAM32 file trial, direct's median Lua allocator peak was
574 kB and the native engine peak was 303 kB. Sorted's corresponding
figures were 572 kB and 303 kB. These counters exclude other process
allocations. The embedded benchmark uses incremental GC with a tighter
pause and bounded steps. In the PC million-row run the store grew from
150 MB to 218 MB direct or 211 MB sorted, and peak native memory was
1.39 MB in both arms. The large run can be repeated with
`python3 benchmarks/index-rebuild.py --profile pc --rows 1000000 --batch 256 --repetitions 1 --output build/index-million.csv`.

Direct batches are the default. Sorted batches saved 14% of engine write
traffic in the million-row pair with about 0.43 seconds longer downtime.
The embedded runs showed a stronger wear contribution from batching and
checkpoints than from sorting. Multi-gigabyte capacity follows the
provider limit. The largest measured store in this study was 218 MB.
