#import "style.typ": *
#show: template.with("Developer guide", version: "0.8.0")
See #link("api-reference.pdf")[API reference] for method signatures and #link("release-0.8.0.pdf")[0.8.0 release notes] for changes since 0.7. The #link("diagrams.pdf")[illustrated guide] follows a read, a write and a tuning session.

= First live query

Run this example from the repository root using Lua 5.4 or 5.5. It uses only the portable modules. The view watches the two most recent unread rows. A closure remembers the number of refreshes between dispatches.

```lua
local persist = require("persist")
local db = persist.open()
local messages = db:create("messages", {
    indexes = {"read", "stamp"}
})
local inbox = messages:where("read", false)
    :orderByDescending("stamp"):take(2)

local refreshes = 0
local sub = inbox:subscribe(function(event)
    refreshes = refreshes + 1
    print(event.revision, #event.added, #event.removed)
end)

db:transaction(function(tx)
    for i = 1, 3 do
        tx.messages:insert({id=i, stamp=i, read=false})
    end
end)
assert(refreshes == 0)
db:dispatch(8)
assert(refreshes == 1 and inbox:first().id == 3)

messages:update(3, {read=true})
db:dispatch(8)
assert(inbox:first().id == 2)
sub:close()
db:close()
```

The first delivery reports two additions. The second reports one addition and one removal. All three messages remain in storage.

== Choose the environment
#image("figures/luapersist-1.svg",width:90%)
- `persist.open()` creates a fresh in-memory database.
- `persist.open("demo")` writes portable snapshot files `demo.0` and `demo.1`. Use a new writable base name.
- `persist.open("demo.mdb", {provider="lmdb"})` loads the optional host binding. Set `LUA_CPATH='./build/host/?.so;;'` after `make host`.
- Pass `{provider=myProvider}` to use a module implementing the architecture contract. Keep a single owner for each path.
#pagebreak()
= Records and queries

== Edit a record
```lua
local person = people:edit(42)
person.address.city = "Parksville"
if persist.isDirty(person) then
    persist.save(person)
end
```

The maintainer prefers this draft-and-save syntax for editing an existing record. Change fields through ordinary Lua assignment and save the draft explicitly. `persist.save(person)` returns the new revision. If the saved record changed or was deleted after the draft was opened, it raises `PERSIST.CONFLICT`. Reload the record and reconcile the edits before trying again.

Provision a collection with `db:create(name, schema)` before entering a transaction. Look up a persisted collection with `db:collection(name)`. Use `insert(row)`, `update(id, patch)` and `delete(id)` for writes. An update replaces supplied top-level fields. Use a draft to remove a field by assigning nil. A draft saved inside a transaction becomes clean after publication. Rollback leaves its edits dirty. Its metatable keeps field names available to the application, so save, revert and dirty checks are module functions. `get(id)` returns detached data or nil. `persist.revert(draft)` restores the last saved baseline.

Use string or signed 32-bit integer IDs. Every indexed field must contain a supported scalar. Choose a consistent type per field. The stored schema supplies the indexes on reopen. Rebuilding indexes requires an explicit migration. Classic records accept plain acyclic tables and scalar values. Table keys are strings or signed 32-bit integers. Functions, threads and userdata cannot be stored directly.

== Compose a query
#table(columns:(1.25fr,2fr),
  [*Method*],[*Behaviour*],
  [`where(field, value)`],[Exact equality. A matching index can restrict the key range. Multiple filters combine with AND.],
  [`where(fn)`, `filter(fn)`],[Run a pure predicate on detached candidate rows. It cannot yield or re-enter the reader.],
  [`orderBy(field)`, `orderByDescending(field)`],[Require a declared index or `id`. Ties use the primary ID. Ordering takes priority over equality for index selection.],
  [`select(field)`, `map(fn)`],[Project a non-nil value. The row ID remains the internal identity for diffs.],
  [`take(n)`, `requireIndex()`],[Stop after n matches. Require an explicit index plan. An ordered traversal may still scan many candidates.],
  [`explain()`],[Return the chosen index, direction, scan flag and limit without executing.],
  [`each(fn)`, `toTable()`],[Visit values and IDs until the callback returns false, or explicitly collect values into an array.],
  [`first()`, `any()`, `count()`],[Execute a fresh query. First returns nil on an empty result.],
)
Query clauses describe a single plan. For an unordered equality on one `id`, the engine can fetch that record directly and check every remaining condition. A rejected record produces the same empty result as a missing ID. The tuner reports `point` for direct reads. Other plans filter, order, project and limit through the selected access path. Repeated projections or orderings replace the prior choice. Repeated limits keep the smaller value.
= Persist Query (PQuery or pq)

Find unread messages from Calgary contacts on enabled accounts. Each message appears once. The database checks both relationships inside the same reader.

```lua
local persist = require("persist")
local db = persist.open()
local contacts = db:create("contacts")
local accounts = db:create("accounts")
local messages = db:create("messages", {
    indexes = {"timestamp", "contactId",
        {name="inbox", fields={"contactId", "unread"}}}
})
contacts:insert{id=42, city="Calgary"}
contacts:insert{id=43, city="Edmonton"}
accounts:insert{id=1, enabled=true}
messages:insert{id=101, contactId=42, accountId=1,
    timestamp=90, unread=true}
messages:insert{id=102, contactId=43, accountId=1,
    timestamp=95, unread=false}

local inbox = messages:where("unread", true)
    :where("contactId", contacts:where("city", "Calgary"))
    :where("accountId", accounts:where("enabled", true))
    :orderByDescending("timestamp"):withStats()

local page = inbox:page(20, {maxCandidates=1})
assert(#page.rows == 0 and page.next)
page = inbox:after(page.next):page(20, {maxCandidates=1})
assert(page.rows[1].id == 101)
print(page.stats.relatedProbes, page.stats.relatedCacheHits)

-- Who has messages but none left unread?
local caughtUp = contacts:where("id", messages, "contactId")
    :whereNot("id", messages:where("unread", true), "contactId")
assert(caughtUp:first().id == 43)
db:close()
```

The first request spends its one visit on message 102. Follow `next` even when the page is empty. Stop when the token disappears. A full page can require one final empty request. Restart at the beginning on `PERSIST.STALE`.

For an ID lookup, any extra equalities run on the one related record. For a reverse lookup, the index must start with all constrained fields in any order. Here `contactId` and `unread` together let the engine answer with one seek. Inspect `caughtUp:explain().related` for the chosen indexes. An uncovered reverse lookup raises `PERSIST.NO_INDEX` during execution.

== Return fields from several collections

Run the following examples before `db:close()` in the inbox example. Use `where` to keep each qualifying message once. Use a join when you need a contact field in the result, or when several matches should yield several results.

```lua
local summaries = messages:join(contacts, "contactId")
    :leftJoin(accounts, "accountId")
    :select(function(m, contact, account)
        return {id=m.id, city=contact.city,
            enabled=account and account.enabled or false}
    end)
    :requireBounded(64):take(20):toArray()
assert(#summaries == 2)

local byContact = contacts:join(messages, "id", "contactId")
assert(byContact:count() == 2)
```

Both keys in the first query come from the message. A missing account passes `nil` to the projection. The reverse join uses the `contactId` index on messages and emits a result per match. A `crossJoin` pairs every left row with every right row. Even a small result can require many candidate visits. Place `requireBounded` on the joined query to cap visits across inputs.

== Count, group and compare

```lua
local unread = messages:where("unread", true)
local counts = unread:countBy("contactId")
assert(counts[42] == 1 and counts[43] == nil)
assert(unread:max("timestamp") == 90)

-- Contact IDs with messages but none unread.
local seen = messages:distinct("contactId")
local pending = unread:distinct("contactId")
assert(seen:except(pending):first() == 43)

messages:eachCountBy("contactId", function(id, count)
    print(id, count)
end)
```

`requireIndex()` applies to the original input of `countBy`, `eachCountBy` and `distinct`. If the desired index is the group key, use an explicit order such as `items:orderBy("owner"):requireIndex():countBy("owner")`.

`groupBy` keeps every result in memory. Choose `countBy` when one number per key is enough. `eachCountBy` can stream groups in index order. Without a suitable order, grouping counts and producing a distinct set can still require space for every unique key.

For a binary compact inbox, declare `contactId` as a required integer and `unread` as a required boolean. A single index on `contactId` and a compound index on `(contactId, unread)` let the two queries below use just the keys. The second query also includes unknown senders. Start from the contacts collection with `where` and `whereNot` when you want only known contacts.

```lua
local unread = messages:where("unread", true)
local groups, counts = unread:orderBy("contactId"):withStats()
    :eachCountBy("contactId", function(id, count)
        print(id, count)
    end)

local senders = messages:distinct("contactId")
local waiting, work = senders:except(unread:distinct("contactId"))
    :take(20):withStats():toTable()
print(groups, counts.primaryFetches, #waiting, work.primaryFetches)
```

Inspect `indexOnly` and `primaryFetches` in the returned statistics. The fast path reads no message bodies. A result limit can still involve many sender groups. Use `requireBounded` for a strict work limit. That keeps the original traversal and its candidate accounting.

== Write from the same filters

#image("figures/luapersist-3.svg",width:95%)

Save a filter without read ordering, projection or pagination. A write evaluates it against the current transaction, including earlier staged edits. Both styles below update message 101. The second call returns zero because the first already set the priority.

```lua
local localContacts = contacts:where("city", "Calgary")
local eligible = messages:where("unread", true)
    :where("contactId", localContacts)
    :where("accountId", accounts:where("enabled", true))
assert(messages:updateMany(eligible, function(message)
    return {priority="high"}
end) == 1)

local changed = messages:updateMany({priority="high"})
    :where("unread", true)
    :where("contactId", localContacts)
    :where("accountId", accounts:where("enabled", true))
    :execute()
assert(changed == 0)

local notices = db:create("notices")
local function welcome(contact)
    return {id=contact.id, body="Welcome to " .. contact.city}
end
assert(notices:insertMany(welcome):from(localContacts):execute() == 1)
assert(notices:deleteMany():whereNot("id", contacts):execute() == 0)
```

With a saved source, `notices:insertMany(localContacts, welcome)` performs the same insert. Running it again against the populated destination would fail on the duplicate ID. To delete from a saved filter, call `notices:deleteMany(notices:whereNot("id", contacts))`. Both styles are atomic. For phone workloads, limit the outer candidates with `requireBounded` and keep the transaction within the configured change cap. Always check the filter before executing a delete. An unfiltered `deleteMany():execute()` removes every record in that collection.

== Reading the planner's decisions

Imagine an empty inbox. If the contacts city index has no Calgary entries, an eligible first page of message IDs can finish with zero messages visited. If Calgary contacts exist, a bounded page might still have no matches and a continuation. Always follow the token.

```lua
-- Run before closing db in the inbox example above.
local eligible = messages:where("unread", true)
    :where("contactId", contacts:where("city", "Calgary"))
local total, stats = eligible:withStats():count()
print(total, stats.visited, stats.primaryFetches)
print(stats.sampled or 0, stats.primaryScan or false)
print(stats.bitmapRows or 0, stats.bitmapBytes or 0)
```

A compact tree count may prefer primary order for a common indexed flag. Use `requireIndex()` to insist on indexed candidates. `explain()` shows the starting plan. Only execution can measure density and decide whether to switch. The membership words share a 4 KiB cap. Lua table overhead, the database cache and the returned list have separate costs. Use bounded pages on the phone when result size can grow.

#pagebreak()
= Observers, streams and reactions

```lua
local badge = db:create("badge")
badge:insert({id=1, unread=0})

local stream = messages:stream(function(receive)
    while true do
        local event = receive()
        print("records", event.new)
    end
end, {mode="count", initial=true})

local rule = db:reaction("refresh-badge", {
    watch=messages, writes={"badge"},
    run=function(event, tx)
        local n = tx.messages:where("read", false):count()
        tx.badge:update(1, {unread=n})
    end
})
```
Register the rule before the writes it should observe. It processes future changes. It rereads current data because the source may already have advanced. Each job receives `chain`, `revision`, `depth` and `items` containing IDs and insert, update or delete operations. Rules run in declaration order for one commit. Each rule has a separate transaction. Volatile rules support `rule:disable()`.

== Choose a notification mode
- `diff` is the default. Events report added, removed, updated and moved rows by ID and position. Limit the observed query to fit the configured window.
- `count` compares cardinality. A replacement can leave the count unchanged.
- `invalidate` sends a dirty hint for changes to the observed collection. It stores no result window.

`initial=true` schedules an initial delivery. A stream starts immediately and should reach `receive()` promptly. Call `pause()`, `resume()` or `close()` on the returned subscription. Use the same controls on callback subscriptions.

== Pump work
```lua
local used = db:dispatch(8)
for _, diagnostic in ipairs(db.errors) do
    print(diagnostic.code, diagnostic.revision)
end
```
Call dispatch periodically. Drain to zero before shutdown, then close subscriptions and the database. Closing drops undelivered view refreshes. Pending volatile jobs prevent close. Keep network operations and other irreversible effects out of rule transactions.
#pagebreak()
= Build and recovery

== Run from the repository root

Run `make docs` to compile the guides, release notes and five diagrams into `build/`. After editing `docs/diagrams.typ`, use `make diagrams` to refresh the checked-in SVG figures for the README and guides. Inspect the resulting files before committing them.
#table(columns:(1fr,2.5fr),
  [*Target*],[*Prerequisites and result*],
  [`make test`],[Lua, luac, LuaRocks and a POSIX shell. Syntax checks, rockspec lint, memory and file suites.],
  [`make lmdb`],[Git, C compiler, Lua headers and pkg-config or `LUA_INCLUDE`. Fetch pinned LMDB 0.9.33 into the ignored build directory and run the host suite.],
  [`make nuttx`],[Python with pexpect and a built NuttX simulator with Lua and a working-directory mount at `/data`. Override `PYTHON` and `NUTTX_SIM` for other layouts.],
  [`make sanitize`],[Clang sanitizer support and the phone project’s Lua 5.4 sources. Set `LUA_SRC` for a separate checkout.],
  [`make docs`, `make verify`],[Compile the guides and research reports. Verify runs host regression, recovery and report checks. See `platform/qualification.typ` for platform checks and `benchmarks/specification.typ` for the current eight-engine workflow.],
)

== Configure limits
Pass a `notifications` table as part of the second argument to `persist.open`. Defaults are `maxDepth=8`, `maxJobs=64`, `maxWrites=256`, `maxPending=128`, `maxWindow=128`, `maxObservers=64`, `residentChanges=128`, `maxReactionItems=256` and `maxErrors=16`. The default write limit counts reaction writes. An explicit write limit includes root writes. Set `maxChanges` to cap distinct changes. See #link("transactions04.pdf")[bulk transactions and recovery]. When both RC5 limits `maxChanges` and `maxWrites` exceed 256, the default reaction list size increases to the smaller of the two. Set `maxReactionItems` explicitly to override it. Window size applies to each diff subscription. Errors retain the most recent diagnostics.

Use the #link("transactions04.pdf")[bulk write guide] for `updateMany`. Express primary ID equality and bounds declaratively to avoid unrelated rows. Function filters keep their original traversal. Automatic jobs trade fewer commits for potentially longer chunk latency. Choose an explicit chunk size for predictable progress intervals. Budget Lua heap separately from the native dirty pages. A direct native scan holds one encoded record and an offset table while the callback owns its decoded input. Automatic jobs also need space for first module load, a writer coroutine, progress delivery and checkpoint encoding. A strict allocator can reject stack growth even when other objects are collectible. Qualify the host allocator with job startup and resume at the intended limit.

For RC5 compatibility, catching an ordinary missing-row `update` or `updateIf` inside a transaction lets the writer insert instead. A stale revision on an existing record, a failed delete or another staging failure aborts the transaction even if the caller catches the error.

== Handle failures
Wrap application boundaries with `pcall`. On `PERSIST.CONFLICT`, reload and merge edits. On `PERSIST.QUEUE_FULL`, drain work before resubmitting a rejected transaction. Inspect `db.errors` for callback and reaction failures. A suspended rule requires deliberate reconciliation. On uncertain I/O errors, reopen and verify state before retrying. Preserve both files if recovery reports corruption.

== Moving from 0.1
The 0.2 rockspec installs the portable core. The optional C binding builds separately. The bridge supports `open_or_new`, `open_or_new_db`, key/value access, bulk changes and `as_tracker` with `commit` reserved. It uses the new data format. Export legacy data separately into a fresh destination and compare keys and values. Never point it at the only copy of a legacy store. The original 0.1 code is retained for reference and excluded from the new package.
#pagebreak()
= Enable durable reactions

Build the native modules and set `LUA_CPATH='./build/?.so;;'`. Use a new path. Open with the same options on every boot. The following example creates a job, closes before dispatch, then recovers and acknowledges it.

```lua
local persist = require("persist")
local function setup(firstOpen)
    local db = persist.open("demo.tree", {
        provider="tree", journal=true
    })
    if firstOpen then
        db:create("incoming")
        db:create("receipts")
    end
    local src = db:collection("incoming")
    db:reaction("receipt", {
        watch=src, writes={"receipts"}, version=1,
        run=function(event, tx)
            tx.receipts:insert({id=event.revision})
        end
    })
    return db, src
end

local db, src = setup(true)
local revision = src:insert({id=1})
db:close()
db = setup()
assert(db:resumeReactions() == 1)
assert(db:dispatch(1) == 1)
assert(db:collection("receipts"):get(revision))
db:close()
```

Journal mode requires persistent storage. The first successful row mutation freezes the ordered rules. Catalog provisioning can precede rule registration. Re-register the entire manifest every time the store reopens. When `db.blocked` is true at startup, confirm authorization and call `resumeReactions()` before dispatch or writes. A caller must keep the same integer version for identical semantics and increase it when semantics change. A changed manifest requires migration.

== Failures
Inspect `db.errors` after dispatch. On a blocked reaction failure, keep the files, diagnose the failure, then reopen and explicitly resume. Never automatically repeat an external action. On `PERSIST.OUTCOME_UNKNOWN` close the handle and verify the committed generation before retrying. In volatile mode drain pending jobs before close. In durable mode close may leave jobs pending.
#pagebreak()
= Native build and measurement

The default phone source path is `$HOME/feature-phone/software`. Override `PHONE_ROOT` and `PYTHON` as needed. Use the same pinned NuttX and apps trees as the phone checkout. The simulator harness stages copies under `build/native-sim` using the existing phone toolchain, Lua tarball, SQLite sources and test VFS.

#table(columns:(1fr,2.2fr),
  [*Command*],[*What runs*],
  [`make native`],[Build the macOS module and run the host suites for tree, mapped and SQLite.],
  [`make native-sim`],[Build the private NuttX image with the lp command. Run contracts, model checks and cross-boot journal cases.],
  [`make tree-check`],[Run the instrumented Lua runner with native adapter and tree under sanitizers. Stop the process at commit boundaries and test a torn root. SQLite amalgamation and VFS objects are outside sanitizer instrumentation.],
  [`make benchmark-legacy`],[Run the base workload three times per runtime and provider. Save `build/bench-base.csv`.],
  [`make benchmark-large`],[Run three expanded host trials per provider. Save `build/bench-large.csv`.],
)

Use the `tree` option for explicit file reads, `mapped` for the macOS read-only experiment or `sqlite` for the prepared SQL provider. All use the same core API. The native test SQLite VFS expects one open database per process. Use synthetic data, individual paths and a single writer. No shared environment registry enforces ownership.

== Reproducing a report
Run the two benchmark targets sequentially with minimal competing work. The report generator `python3 scripts/results.py` reads the complete CSVs and refreshes the Typst tables. Run `make docs` to render them. The included tables record the reference runs. Treat changes in compiler options, simulator timing or storage configuration as new experiments.

== Comparing SQL and LuaPersist
Run `make five` on the Mac with Lua development headers, pkg-config, a C compiler and the phone checkout. The harness builds two direct SQL clients and uses three LuaPersist adapters. Run this target separately from builds or tests that could compete for I/O. Results, the memory counters and the same-store control are described in `five.typ`. The published tables can be rendered with `make docs` without rerunning the benchmarks.

#pagebreak()
= Using compact collections
```lua
local persist = require("persist")
local db = persist.open("scratch.db", {
    provider="tree", layout="binary"
})
local messages = db:create("messages", {
    slot=2, version=1, indexes={"stamp"},
    fields={{"stamp","integer"}, {"body","bytes"},
            {"read","boolean","optional"}}
})
messages:insert({id=1, stamp=42, body="hello", read=false})
assert(messages:where("stamp",42):first().read == false)
db:close()
```
Use a fresh path for this example. Reopen with the same database layout and look up the persisted collection by name. The ID is implicit. Use signed 32-bit integers, byte strings, booleans and explicitly declared float fields. Omitted optional fields decode to nil. Index only required fields. The native provider still limits encoded values to 1,728 bytes and keys to 256 bytes. A field list does not reserve room for oversized attachments.

=== Storing Lua floats

Classic records and binary collections with `codec = "legacy"` store a Lua float directly, including values inside nested tables. With the compact codec, declare `{"loss", "float"}` in the field list and write `{id = 1, loss = 0.025}`. A float field requires a Lua float. Use `1.0` when the value is an exact whole number and should still have Lua’s float subtype. Pass the optional marker as the third element to allow absence.

The wire payload uses eight bytes in IEEE binary64 order. Signed zero and infinities round-trip. NaN round-trips as NaN and Lua still compares it unequal to itself. NaN payload bits are runtime-dependent. On a Lua build with binary32 numbers, reads reject values that would lose precision with `PERSIST.FLOAT_RANGE`. Write precision is limited by the source Lua runtime.

Float values can be read through an integer or string ID, included in a covering projection, or tested with a predicate such as `where(function(row) return row.loss < 0.1 end)`. Keep float fields out of ID and index declarations. Private projection and mutation allowlists, Sensitive and Secret host result types, and the restricted MessagePack and CBOR profiles keep their existing type contracts.

Existing non-float bytes and schemas retain their encoding. Before deploying a float schema or writing floats into a classic collection, upgrade every process that might read it. Keep a pre-upgrade snapshot if older SDK readers must remain usable. Changing a compact field’s declared type requires a schema migration.


Binary layout defaults to `codec="compact"`. Select `"legacy"`, `"cbor"` or `"msgpack"` for generic maps under binary keys. These choices persist per collection. Leave layout unset for classic databases. Keep the process locale fixed to C for stable sorting.

== Copy and cutover
Quiesce writers, resume and drain reactions, and explicitly register every collection on both handles. Give the fresh target no journal, rules or observers. Then call the copier with the complete collection list and a batch size.
```lua
local copy = require("persist.migrate")
local counts = copy(source, target, {"contacts", "messages"}, 20)
```
Only listed data moves. IDs survive and indexes rebuild. Revisions restart. Discard old edit handles. Verify counts, relationships and indexes after closing and reopening the target. Switch application ownership only after those checks. On failure discard the partial target and keep the source. Two SQLite handles may exceed the shared 256 KiB limit. The test stages through a separate native tree, closing each SQLite handle before opening the next. Budget space and protect scratch data accordingly.

#pagebreak()
= Native storage laboratory
Run `make verify`, `make lua32` and `make study` in the standalone project. The last command checks out pinned dependencies into the ignored build directory, builds a private simulator, runs fault tests, compiles Cortex-M33 objects, collects CSV trials and regenerates the storage report. Use the existing phone checkout and its Python environment with pexpect. Host prerequisites include Homebrew OpenSSL 3 and Zstandard, Lua with pkg-config, the Arm bare-metal GCC toolchain, Typst and the existing simulator tools. See `scripts/study-deps.sh` for exact revisions.

For the host laboratory, put `build/study/?.so` first in Lua's C module path before loading the native provider. The regular module rejects requests for transforms. The private simulator supports packing, prefix coding and LZ4 with optional Mbed TLS. Zstandard is host-only.
```lua
local options = {
    provider="tree", layout="binary", compression="lz4"
}
-- Disposable host test key, unique to this synthetic database.
options.encryption = {keyFile=privateTestKeyPath}
local db = require("persist").open(freshTestPath, options)
```
Use a private directory and an owner-only regular file containing exactly 32 random bytes. The macOS simulator accepts only `/data/test.key` on its temporary host mount. Never use production keys. To isolate authenticated encryption from compression, omit the compression option. To measure packing alone, use `compression="pack"` without encryption. Keep the same transforms for every open. A new format or key needs a fresh store. Treat an open error as a failure. Do not retry with weaker settings.

== Reading measurements
The CSVs in `build/study` have one timing row per operation and trial. Storage counters and memory peaks repeat across operation rows. Select one row per trial for these fields. The binary workload changes only message bodies. The screen CSV measures page codecs outside the database. The Arm and RAM CSVs contain compiler results. Rebuild all documents with `make docs` from the included Typst tables.

#pagebreak()
= Reading a bounded inbox
```lua
local recent = messages:orderByDescending("stamp"):take(20)
local full = recent:toTable()
local peers = recent:select("peer"):toTable()
```
The example assumes an indexed stamp and a required peer field. A compact tree collection with a secondary ordering, no filters and a limit through 128 can execute either result in one native call. A projection on a missing optional field still raises `PERSIST.NIL_RESULT`. Use a function when fallback values are needed. Keep callbacks outside the storage transaction for UI work.

== Repeat the seven-path study
Use the prerequisites of the storage laboratory and run `make seven`. The target runs sanitizer and simulator tests, cross-compiles the STM32 lab adapter, reconstructs earlier source revisions in temporary directories, runs all four phases and collects a separate write trace. The reconstruction uses the version patches bundled in `spec/seven/versions` against this source snapshot. Preserve the snapshot when changing the implementation. The command updates the CSVs, measured tables and report. Narrative figures describe the delivered run.

To retest compatibility, run `python3 scripts/seven-replay.py compat` after the study modules have been built. It creates throwaway stores using the original engine, writes with the new engine and checks the original reader again. The CSV for each phase contains ten operation rows per trial. Repeated memory and file fields apply once per run. Use the measured tables for latency comparisons.

== Hardware test build
`bash scripts/seven-arm.sh` uses the objects produced by `bash scripts/m33.sh`. The result is a relocatable lab link. Supply `lp_board_rng`, `lp_board_test_key`, the HAL tick, runtime and required HAL support before running on a reserved test target. The key name is a test identifier. Never put production keys into this API. The board must provide exclusive ownership of the peripheral, healthy entropy and a working millisecond timebase. The output lists unresolved symbols in `build/seven/arm/externals.txt`.

#pagebreak()
= Indexed equality and covering fields
For a compact native tree, a single equality filter on a secondary index followed by `first()` automatically uses one native call inside the read transaction. A scalar selection also works. Query construction stays in Lua. Existing indexed collections require no schema change to use fusion.
```lua
local contacts = db:create("contacts", {
    slot=1, indexes={"phone"},
    fields={{"phone","bytes"}, {"name","bytes"},
            {"blocked","boolean"}, {"notes","bytes","optional"}},
    cover={phone={"name","blocked"}}
})
local byNumber = contacts:where("phone", normalized):requireIndex()
local display = byNumber:select("name")
local plan = display:explain()
local name = display:first()
local original = byNumber:first()
```
You can reuse `byNumber` after calling `display:first()`. Each call reads the current data. Adding `requireIndex()` to a filter leaves the original query unchanged and still raises `PERSIST.NO_INDEX` at execution if no suitable plan exists.

The example assumes a binary layout and normalized phone strings. Define the index first. The cover list names additional fields. The indexed field and ID are implicit. Use a compact schema and list only declared fields. Omitting `cover` retains the original reference-only index. Partial coverage can satisfy a selected name or flag. Reading a complete record requires a primary lookup unless all fields are covered. A missing optional scalar still raises `PERSIST.NIL_RESULT`. A missing row returns nil. Boolean false remains a valid result.

`explain().fusedFirst` indicates whether calling first can take the fused path in the current context. `covering` indicates that index data suffices for this plan. Active writes and custom functions retain general evaluation. A compound index may also support a fused ordered read. The API creates no reusable statement handles. Updating the coverage declaration requires verified copy to a new store. Readers without the matching declaration reject the schema.

== Reading a time window on PTree

#image("figures/luapersist-2.svg",width:95%)

PTree is LuaPersist’s native storage engine. The provider option remains `provider="tree"`. Try a date range on your existing binary store first. For a relationship to a contact with one indexed city equality, PQuery can check the exact city and ID key without fetching the contact record. `explain().related[1].membership` identifies that index. `stats.membershipProbes` counts the lookups performed.

When a city has no contacts, the first page can finish after checking the city index. This also works for previews without a covering index on eligible compact stores. The first relationship must be a positive comparison against an ID, with an ID or declared integer on the message side. An existing city with no eligible messages may still require scanning the window. A page with no rows and a continuation still needs another call.

If a list mostly shows unread message IDs, a covering timestamp index can save another read for every candidate. This example creates a fresh binary schema on an open trusted Standard handle. The timestamp and ID already belong to the index. Keep large bodies out of it.

```lua
local contacts = db:create("contacts", {
    slot=1, fields={{"city","bytes"}}, indexes={"city"}
})
local messages = db:create("messages", {
    slot=2, indexes={"timestamp"},
    fields={{"contactId","integer"},{"timestamp","integer"},
            {"unread","boolean"},{"body","bytes"}},
    cover={timestamp={"unread","contactId"}}
})
contacts:insert{id=7, city="Calgary"}
messages:insert{id=42, contactId=7, unread=true,
                timestamp=100, body="See you soon"}
local recent = messages:where("unread", true)
    :where("contactId", contacts:where("city","Calgary"))
    :between("timestamp", 90, 120):orderByDescending("timestamp")
    :withStats()
local ids = recent:select("id"):page(20, {maxCandidates=128})
assert(ids.rows[1] == 42 and ids.stats.primaryFetches == 0)
local previews = recent:select({"id","body"})
assert(previews:explain().deferredPrimary)
local page = previews:page(20, {maxCandidates=128})
assert(page.rows[1].body == "See you soon")
assert(page.stats.primaryFetches == 1)
```

When you filter by account too, add `"accountId"` to the schema and cover list. Follow `page.next` even on an empty page. Changing a covered flag or account rewrites the index entry. For a mostly read inbox, compare a compact compound index on `{"unread","timestamp"}` instead. It narrows the scan to the relevant flag while preserving the timestamp and ID order. Check the added write traffic before migrating.

=== Getting the newest unread IDs for one contact

On a binary collection with a compound index over `{"unread","timestamp"}`, the index supplies unread messages in time order. PQuery still checks the contact on each message. The following example assumes an open database with that index and an integer `contactId`.

```lua
local messages = db:collection("messages")
local inbox = messages:where("unread", true)
    :where("contactId", 1)
    :orderByDescending("timestamp")
    :select("id"):take(20)

local ids, work = inbox:withStats():toTable()
print(#ids, work.visited, work.primaryFetches)
```

The limit counts matches. On the skewed test store, 20 IDs require 293 visits. Adding `inbox:requireBounded(128)` before execution raises `PERSIST.BUDGET` on that store. To yield between groups of candidates, build the same query without `take` and use `page(20, {maxCandidates=128})` with continuation tokens.

For a compact native read with one extra equality and at most two equality filters in total, the binding can check fields without constructing a Lua record per visit. Select a single field and limit the output to 128 rows or fewer. An absent optional value fails an equality test. Selecting a missing value on a matching row still raises `PERSIST.NIL_RESULT`. This optimization leaves the primary read count unchanged.

=== Returning IDs from the index

For a frequent contact inbox, add this entry to the collection's index list when declaring a new binary store.

```lua
{name="contactInbox", fields={"contactId","unread","timestamp"}, compact=true}
```

Use the same query as above. The first two fields identify one contact's unread messages. The timestamp and implicit ID supply their order. A compatible native reader can return the IDs directly. Check the plan with `inbox:explain().indexOnly` and run `inbox:withStats():toTable()`. On the same skewed fixture, the query now visits 20 entries, fetches zero primary records and decodes zero row bytes. A budget of 20 succeeds. Reading full messages still fetches the matching rows.

Keep the shorter contact and unread index if you also rely on fast results in ID order. Adding an index costs space and work on inserts, deletes and edits to the indexed fields. Existing stores need an explicit index build. A query never creates one automatically.



== Saving and benchmarking
Insert, update and delete commit automatically outside an explicit transaction. A draft from `edit()` stays private until `persist.save(draft)`. A row returned by a query is detached. Mutating it does not persist anything.

Use `make lookup` to run the checks, rebuild the previous implementation in an isolated directory and compare all eight cases. See `build/lookup/results.csv`. Select one operation per trial for repeated memory fields. The reported timings describe the delivered run.

#pagebreak()
= Memory-aware Lua usage
A query may be shared safely between consumers. Derive child queries without mutating the parent. Hold each subscription handle and close it when its view is no longer needed.
```lua
local recent = messages:orderByDescending("stamp"):take(20)
local inbox = recent:subscribe(refreshInbox)
local preview = recent:subscribe(refreshPreview)
-- When both views are dismissed
inbox:close()
preview:close()
```
During dispatch, unfiltered diff subscriptions on the same query object can share the new snapshot when no projection function is present. A separately constructed equivalent query has a separate identity. An invalidation subscription avoids retaining a row window when the view only needs to know that something changed.

== Collector selection
The dedicated NuttX Lua 5.4 test task selects generational defaults. In a shared VM the runtime owner controls GC. No database open or close changes it. Test alternate settings in a fresh private Lua 5.4 VM. Choose one policy at startup and measure the complete application. The following calls show the generational configuration and the separate incremental lean experiment.
```lua
collectgarbage("generational")
-- In a separate test VM for the incremental experiment
-- collectgarbage("incremental", 120, 300, 13)
```
== Rebuilding the profile
Run `make memory` with the toolchain from the native study. The build copies Lua into an ignored directory before adding timing hooks. Scripts reconstruct the five historical code stages from the delivered version patches. CSVs 0 through 5 under `build/memory` are successive library stages. File 6 holds collector settings. Files solo2 through solo6 are isolated controls. Stage 1 is its own control.

Read the `all` row once per process. Other rows cover individual phases. Divide phase growth by sample count for bytes per operation. RSS and retained fields repeat across the process. Pause durations and CPU times use nanoseconds. The 8d case uses distinct query objects. Use `make verify`, `make lua32` and `make seven-check` for regression, simulator and sanitizer runs.

#pagebreak()
= Bulk writes and file sizing
```lua
local p = require("persist")
local db = p.open("activity.db", {
    provider="tree", layout="binary", compression="lz4",
    maxBytes=2*1024*1024, trimBytes=16*1024,
    journal=true, compactJournal=true
})
local events = db:create("events", {
    slot=1, indexes={"stamp"},
    fields={{"stamp","integer"},{"text","bytes"}}
})
-- Register every durable rule before resuming or writing.
if db.blocked then db:resumeReactions() end
if not events:any() then
    events:insertMany(25, function(i, row)
        row.id, row.stamp, row.text = i, i, "Event "..i
    end)
end
local s = db:space()
print(s.fileBytes, s.reusableBytes, s.tailBytes)
db:close()
```
For a numeric insert, omitting options and passing an empty options table use the same callback rules. An explicit `notifications.maxChanges` preserves change tracking for nested writes. The callback receives a cleared, borrowed table. Fill it synchronously and discard the reference. Use a nonnegative integer count. An explicit `maxChanges` bounds each atomic transaction. Success returns the count. Duplicate keys, invalid fields, exceptions and yields roll back the batch. An enclosing writer also aborts if it catches a batch error. Split imports at explicit commit boundaries when required by queue, dirty page or space budgets.

Compact journal writing requires durable journaling. A new reader accepts mixed old and new descriptors. Drain all compact jobs and chains before downgrading. Record editing and legacy helpers load on first use. The benchmark compiler strips trusted modules for a matching Lua version, number widths, endianness and instruction format. Keep source as the default for development. Rebuild for a different target ABI.

#pagebreak()
= Native capacity policy

== Choosing a cache and a write budget

Choose these settings for each open. The read cache grows toward `cachePages`.
The separate `dirtyPages` limit bounds staged tree pages. A larger write budget
can reduce repeated spills when inserts rotate across many groups of a
compound index. Increasing the read cache alone cannot do that.

```lua
local opts = {
    provider="tree", layout="binary",
    compression="lz4", encryption={keyFile=keyPath},
    cachePages=32, dirtyPages=32
}
-- Use the regular native build for this larger configuration.
if desktop then
    opts.cachePages, opts.dirtyPages = 256, 128
end
local db = persist.open(path, opts)
```

These examples use a file key on a host. Retain the platform key handle
on a device. The RAM32 build caps the read cache at 32 pages and the dirty
budget at 34. The regular build accepts up to 2,048 cache pages in multiples
of 16 and up to 128 dirty pages. For an intermediate system, try 64 dirty
pages and measure the actual workload. A dirty page holds 4 KiB of data.
Budget separately for the read cache, management data, frame buffers and
Lua. The fixed 384 KiB pool covers the native RAM32 owner, not the entire
application. Defaults and transaction semantics are unchanged.

== Storage limits

Use `maxBytes` and `trimBytes` with tree or mapped providers. Reapply them on each open. For unencrypted files choose five through 32,768 units, each 4 KiB for classic or 256 bytes for compressed. Encrypted LPS3 files use 512-byte units and allow 40 KiB through 3 GiB. Allow additional space for the writer, indexes, journals and two recovery generations. A cap below the existing length fails open with `PERSIST.SPACE_LIMIT`. Raise the cap by closing and reopening with a larger valid limit. The default uses the full address range.

An omitted or zero trim threshold disables automatic truncation. A positive integer through the cap specifies the minimum free suffix in bytes. Start with a threshold large enough to avoid repeated truncate and regrow cycles. Trimming runs after a successful dirty commit. It may add a filesystem sync. A maintenance failure increments `trimErrors` and leaves the committed transaction successful. A full classic writer can raise `PERSIST.WRITE`. A framed writer can raise `PERSIST.COMMIT` during publication. Keep the existing recovery procedure for `PERSIST.OUTCOME_UNKNOWN`.

== Reading the metrics
Call `db:space()` between transactions. Byte counts measure logical file extent and allocated units. Filesystem blocks and erase units may differ.
#table(columns:(auto,1fr),
[Field],[Meaning],
[`fileBytes`, `limitBytes`],[Current length and configured ceiling.],
[`unitBytes`],[Physical allocation unit.],
[`liveBytes`],[Data reachable from the newest root, including shared pages.],
[`previousBytes`],[Data retained only for recovery.],
[`reusableBytes`],[Free full data units within the file.],
[`tailBytes`],[Free suffix eligible for return, already included in free space for aligned files.],
[`trims`, `trimErrors`],[Successful and failed maintenance operations since open.])
The descriptor slots are separate. A new classic file initially contains one slot. The second is created during first publication. Other providers reject the sizing options. Run `make seven-check` for the fault, recovery and descriptor tests and `make footprint` for the independent controls and stripped simulator run.

#pagebreak()
= Leaf merging and idle maintenance
Both policies are optional and available for native tree and mapped stores. Existing files need no migration. The owner decides when the database is idle. The SDK does not create a background thread.
```lua
local db = require("persist").open("inbox.db", {
    provider="tree", mergeLeaves=true, trimBytes=16384
})
-- Invoke once per idle opportunity after a purge.
local function maintain()
    local done = db:compactStep(4)
    return done, db:space()
end
```
Set `mergeLeaves=true` to check a sparse leaf after deletion. The default is false. The `merges` field of `db:space()` counts committed joins from both policies since open. Live bytes show the allocation still reachable from the current root. A reduction can precede a drop in file length.

Call `compactStep` between transactions outside dispatch. The optional integer budget defaults to 4 and ranges from 1 to 32 leaf visits. A false result requests another idle opportunity. A true result completes the pass. Later calls on the same unchanged handle do no work. Stop scheduling at completion or on error. A new foreground commit invalidates progress. A busy system can therefore defer completion. Never spin waiting for a quiet database.

Explicit compaction trims eligible suffixes down to a byte when automatic trimming is disabled. A positive configured trim threshold still applies. Maintenance may perform a durable write and sync. Keep spare headroom for both recovery generations and new pages. Merging and relocation can raise transient space usage.

Invalid configuration or budgets report `PERSIST.MERGE_OPTION` or `PERSIST.COMPACT_BUDGET`. An unsupported provider reports `PERSIST.SPACE_PROVIDER`. A busy handle reports `PERSIST.BUSY`. On `PERSIST.COMPACT`, stop, inspect space and I/O health, and schedule a fresh pass only after addressing the cause. On `PERSIST.OUTCOME_UNKNOWN`, close and reopen before further transactions. A post-publication trim error increments `trimErrors` separately.

#pagebreak()
= Storage capabilities and large reads
Existing file paths retain their format. Native tree queries with an ordered secondary index, compact schema, explicit positive limit through 2,147,483,647, no predicates and an optional scalar field projection can use the native materializer. Only the first 128 array slots are reserved in advance for large requests. The requested rows still consume memory. A read of 10,000 complete messages exceeded 6 MiB in the host fixture. Use `each` to stream when results do not need to coexist.

For a dedicated raw partition the board service supplies an `LPDevice` from `native/storage.h`. Pass a generation-aware readiness callback, exact sector read/write and a durable flush. The service owns the context and must keep it alive. Provision a dedicated uniformly erased range once using `tree_open_device(&device, 1, method, keyfile)` and close it. This is a trusted platform operation. A normal open uses zero. Never provision a mounted partition. Never reformat after an open failure.

Trusted C code calls `lp_push_device(L, &device)` once per exclusively owned partition. Pass this Lua userdata in place of a path to `persist.open(partition, {provider="tree", compression="lz4"})` for an LZ4-formatted block range. A second active open on the same token fails. Use one token per range and revoke old generations on removal. Close and reacquire after I/O or flush failure. There is no raw-device path constructor in Lua.

`db:space().fixedMedia` distinguishes fixed capacity from a growable file. Omit `trimBytes` and `maxBytes` on fixed media. The latter may only equal the provisioned capacity. Merges free internal units. Compaction does not shrink a partition.

#pagebreak()
= Using the 0.3 release candidate
Use the RC1 rockspec and its complete module list from the local candidate. The older rockspec omits the new modules. Native adapters build separately. Run `lua spec/sdk/example.lua` for a complete example. The SDK report includes the same code, operating limits and measured tradeoffs.

#table(columns:(1fr,1.6fr,1fr),inset:4pt,
[Task],[Public method],[Fixture in spec/sdk],
[Resolve visible IDs],[`getMany(ids)`],[contract.lua],
[Compose a page],[`where`, `orderByDescending`, `thenByDescending`, `select`],[large.lua],
[Directory / interval],[`startsWith`, `between`],[contract.lua],
[Page navigation],[`page`, `after`, `before`],[example.lua],
[Bound and diagnose],[`requireBounded`, `explain`, `withStats`],[contract.lua],
[Live first page],[`take`, `subscribe`, `dispatch`],[reactive.lua],
[Guard edits],[`getWithRevision`, `updateIf`, `deleteIf`],[contract.lua],
[Resume a copy],[`require("persist.rebuild")`],[rebuild.lua])

== Data and order
Pass a dense array of 0 to 256 string or signed integer IDs to `getMany`. One read returns one detached entry per input in order. Each entry contains `id`, `found` and, when found, `value`. Duplicate values are independent. Split larger jobs into batches and guard against inter-batch revision changes. Use ordered windows for contiguous results and `each` for streaming exports.

A named projection accepts 1 to 32 unique nonempty field names. Missing fields are omitted and false is retained. Scalar selection still rejects nil. A compound index has a unique name and 2 to 32 unique required fields. Omit the implicit ID. The encoded compound key must fit 256 bytes. Treat fields as typed within the application. Ranges accept matching integer or string endpoints. Defaults include both ends. Set `includeLow=false` or `includeHigh=false` in the fourth argument to exclude an end. Reversed bounds fail. A prefix may contain arbitrary bytes. An empty prefix matches all strings. Normalize names before storage. Prefix lookup cannot replace arbitrary substring search.

== Work and continuation
Choose a limit of 1 to 128 for `page(n)`. Use a budget larger than the page. A full page probes for another match. At the ceiling, even an unproven end of data raises `PERSIST.BUDGET`. No partial page is returned. Streaming visitors can already have run, so avoid external effects. Use `take(n)` for nonpaginated windows. A primary order replaces earlier ties. Ties and ID follow the primary direction. Mixed directions fail. Advanced queries require an ordered provider and execute outside a writer. Point reads and existing 0.2 plans retain their transaction behavior.

#pagebreak()
= Operating a live list
Keep a trusted subscription to `inbox:take(12)` and dispatch outside a transaction. The callback receives detached added, removed, updated and moved lists with IDs and positions. Moves reflect relative order among surviving IDs. Fetch visible rows after invalidation. Coalescing or resume can set `event.resync` on a change. A net unchanged projection stays quiet. An exhausted refresh budget sends `invalidate=true`, `resync=true` and a code, then pauses the subscription. Replace the plan or explicitly resume after fixing the cause. A callback failure closes the subscription and leaves a sanitized diagnostic. Observe exact counts with `{mode="count"}` on a separate service schedule. A busy count in the same dispatch can delay other observers.

Use a fresh handle and scope string for each authorization context. The service must stop delivery, close subscriptions, discard app buffers and reject queued results on lock, expiry or operator change. Drain only authorized jobs or use journal recovery before closing the database. A scope string binds cursors and grants no access. Never pass handles or tokens to untrusted code. Forward only authorized bounded projections. Durable local reactions cannot authorize external effects. Network or payment operations need an authorized outbox and independent reconciliation.

== Conflict and recovery
Read `local row, rev = items:getWithRevision(id)`. Missing rows return nil. Call `items:updateIf(id, patch, rev)` or `items:deleteIf(id, rev)` against the same store. A conflict requires reloading and reconciling the draft. An update merges fields and cannot change the ID. Within one transaction use the current staged revision. Use a single transaction for paired updates. `insertMany(count, fill)` borrows a cleared table per invocation and respects the transaction change cap. Each committed batch is independent.

#table(columns:(1fr,1.65fr),inset:4pt,
[Code after PERSIST.],[Recovery],
[PLAN / NO_INDEX],[Inspect effective capabilities and correct the declaration. Never weaken record protection.],
[BUDGET],[Narrow the prefix or revise an approved work limit.],
[PAGE / TOKEN / STALE],[Discard cursor and refresh from the first page. Anchored subscriptions are rejected.],
[RANGE / INDEX / PROJECTION / BATCH],[Correct the arguments. Reject holes and duplicate field names.],
[CONFLICT],[Reload the item before merging.],
[SCHEMA / MIGRATION / VERIFY],[Keep the original. Check source generation, revisions, schema and staging contents.],
[RECOVERY_REQUIRED],[Stop delivery and recover. If commit outcome is uncertain, reopen and reconcile durable state before retrying.])

#pagebreak()
= LP Tuner and index recommendations

The #link("tuner.pdf")[LP Tuner guide] includes a complete memory-store example and illustrates how the write budget changes the decision. The following sections cover production measurement and replay.

The full LuaPersist package includes the optional, pure-Lua `persist.tuner`
module. Attach one tuner to a trusted Standard workload and read the report
outside transactions.

```lua
local persist = require("persist")
local tuner = require("persist.tuner").new({
    maxShapes = 128, maxCollections = 32, minExecutions = 3,
})
local db = persist.open(nil, {tuner = tuner})

local messages = db:create("messages")
for id=1,5 do messages:insert{id=id, unread=id<=2} end
for i=1,3 do assert(#messages:where("unread", true):toArray() == 2) end
local report = tuner:snapshot()
local candidates = tuner:recommend()
assert(candidates[1].definition.field == "unread")
db:close()
```

Query telemetry groups executions by collection, equality fields, ordering
and direction, range type, limit, and the path and index actually used.
Cursor and seek paths report visited and returned rows. Native first and
window fast paths and maintained counts report result counts with visits
marked as unavailable.
Query metrics exclude reads inside write transactions. Confirmed
missing-index failures count as evidence. Function predicates are opaque to
the advisor. Telemetry retains schema names and counters in memory. It
omits row IDs, predicate values, range endpoints, row contents and tokens.

PQuery shapes retain predicate order and record each relationship's local
field, related collection and field, fixed equality field names, negation,
and selected probe index. `relatedProbes` counts exact related lookups
including misses. `relatedCacheHits` counts reused decisions. Both are
separate from outer visits. Full bitmap counts, long multi-collection reads and incremental range pages also report `bitmapRows` and
`bitmapBytes` for the rows read and the bytes in the bitmap words. For a full PTree traversal with multiple ID relationships, `each` or `toTable` can switch to reader-local maps after 1,024 uncached probes. An indexed related equality can supply the matching IDs directly. Other eligible relationships can require scanning the related collection. Use `take` for a short result or `requireBounded` to exclude that build. For long bounded range queries on PTree, the SDK can build one related index map over several pages. It examines up to 128 related index entries per request in addition to your outer candidate limit. Sum `bitmapRows` across the pages to measure this work. The allocating page reports `bitmapBytes` once. The 4 KiB word limit excludes Lua table overhead. Large multi-collection builds request one step from a running Lua collector after the bitmap replaces its point cache. This does not bound the final array. Prefer `each` with a consumer that releases rows on the phone. A growing Lua array can temporarily require both allocations during resize. Release unused tokens promptly. Independent traversals can retain separate maps. Use `requireBounded` for an explicit visit budget without the incremental build.

Bounded page shapes include
`maxCandidates`, `boundedPages` and `emptyContinuationPages`. A final empty
page without a continuation only increments `boundedPages`.

For a reverse lookup blocked by a missing index, `missingRelatedIndex`
counts the failure and visits remain unavailable. The tuner proposes a scalar
index for a related key alone, or a compound index beginning with that key
followed by the fixed equality fields. The candidate targets the related
collection, whose committed writes supply the workload count. A candidate
starts with status `"needs replay"`.

The snapshot includes committed row changes per collection and counts of
committed, empty, aborted and uncertain application write transactions.
A failure during provider commit is conservatively classified as uncertain.
Schema and maintenance operations are outside the workload counts.
`droppedQueries` counts executions beyond the shape or metadata limits.
`unattributedRows` counts committed row changes beyond the collection or
metadata limits. Names are limited to 128 bytes. Each shape admits up to
32 predicates, including fixed related conditions, and up to 32 sort fields.
Existing counters continue to accumulate when the configured capacities fill.
Call `tuner:reset()` to start a new window, including after a schema change.

Each candidate has an `operation`, `collection`, `name` and `definition`
matching the offline index request. Review the evidence fields alongside
that request. The advisor prioritizes missing-index executions, then
observed discarded rows and execution frequency. Discarded rows measure
work in the current plans. Committed row changes give the write volume.
Test representative values on a disposable copy to measure the new
index's actual read, write and storage costs. Untyped fields can require
additional data validation before they can be indexed.

```lua
local index = require("persist.index")
local candidate = assert(candidates[1])
-- testDb is an exclusive maintenance handle on a disposable copy.
local job = index.start(testDb, {
    operation = candidate.operation, collection = candidate.collection,
    name = candidate.name, definition = candidate.definition,
})
while not job.done do
    job = index.step(testDb, {rows = 20, bytes = 32 * 1024})
    assert(not job.paused, job.reason)
end
```

== Score matched replay evidence

A candidate has status `"needs replay"` until the caller supplies paired
measurements. Replay the baseline and indexed stores from the same seed
with the same results, operations, transaction boundaries and provider
settings. Measure read CPU nanoseconds and engine-submitted write bytes in
separate cohorts. Start the write counters after setup and maintenance.
Measure the one-time build separately.

```lua
local scored = tuner:recommend({
    policy = {maxExtraBytes = 8192, readNsPerExtraByte = 2},
    replay = {{
        collection = candidate.collection,
        definition = candidate.definition,
        reads = {{
            calls = 1000, samples = 50,
            beforeNs = baselineReadNs, afterNs = indexedReadNs,
        }},
        writes = {{
            calls = 20, samples = 2,
            beforeBytes = baselineWriteBytes, afterBytes = indexedWriteBytes,
        }},
    }},
})
```

The example policy charges two nanoseconds of read CPU per additional
byte written. Choose policy values for the deployment. In each cohort,
`samples` is the matched operation count in each arm and the before and
after values are totals for that arm. `calls` is the projected operation
count in the chosen window. Use the same window for both the read and write
cohorts and the budget. Use separate write cohorts for inserts, deletes and
updates when their costs differ. An explicit empty `writes` array describes
a read-only window. Missing paired evidence leaves a candidate at
`"needs replay"`. The caller supplies replay values for each evaluation.

Results report `readNsSaved`, `extraWriteBytes` and `score` when measured.
Extra bytes are the positive part of the projected net write increase.
The score subtracts `extraWriteBytes * readNsPerExtraByte` from the projected
read CPU savings. A candidate over the cap has status `"over write budget"`.
A candidate within the cap with a zero or negative score has status
`"insufficient gain"`. A candidate within the cap with a positive score has
status `"recommend"`. These candidates appear first in descending score
order. The remaining candidates keep their workload evidence order. Evaluate
each index against the catalog used in its replay.

== Compare a query rewrite with a new index

```lua
local tuner = require("persist.tuner")
local q = messages:where("archived", false):where("folder", folder)
local advice = tuner.queryAdvice(q)
print(advice.current.plan.index)
for _, alternative in ipairs(advice.alternatives) do
    print(alternative.plan.index, table.concat(alternative.filterOrder, ", "))
end
```

Call this on an idle trusted Standard handle. Each variant includes a
runnable `query`, its `plan` and its `filterOrder`. These query objects hold
the caller's predicates as ordinary Lua queries do. Export the field
names and plan measurements for reports. The advisor uses the planner
to check each eligible first predicate, preserving the source query's
projection, limit and other execution options. It accepts unordered
equality filters on distinct fields. An exact ID already has priority.
A proposed compound `newIndex` includes the request fields for
`persist.index.start`. Replays supply the cost evidence.

For the example, compare the current query with existing-index variants
on the same catalog. Run their ordinary terminals and collect visits
from a separate telemetry pass. Build the candidate offline on a
matching disposable copy and replay the best existing query there.
Compare complete results in the same order. Use the same write sequence
for each arm to measure incremental write bytes. Keep offline build
bytes separate.

`benchmarks/query-advisor.lua` runs this comparison with six trial
orders. From the SDK root with a matching native module in `LUA_CPATH`,
pass a fresh disposable path prefix, a disposable key file and the
loaded crypto provider label (`mbedtls` or `openssl`). Each run emits CSV
with visits, CPU time and write bytes by operation group.

== Generate a query advisor report

```sh
lua benchmarks/query-advisor-report.lua \
  --title="Query advisor replay" --baseline=current \
  benchmarks/results/query-advisor/synthetic.csv \
  benchmarks/results/query-advisor/synthetic-pquery.csv > report.html
```

The synthetic CSVs contain recorded trials from the examples in
`benchmarks/results/query-advisor/synthetic.html`. To regenerate the
relationship CSV, run `lua spec/sdk/pquery-tuner.lua tree STORE binary CSV`
with a fresh disposable store path, a CSV output path and the host native
module available.

The same renderer accepts CSV from any workload, with one line per
variant and trial. Quote fields containing commas or double quotes. Use `arm` for the variant and `trial` for its pair ID.
An optional `group` separates different execution contexts, such as
providers or cache configurations. The synthetic driver's `crypto`
column also groups its trials. Use `armLabel` and `index` for display names.
The default baseline arm is `current`. Optional `--context`, `--decision`
and `--notes` add plain-text context to the report.

#table(columns:(1fr,2.2fr),inset:5pt,
  [Evidence],[CSV columns],
  [Row visits and results], [`probeReads`, `visits`, `returned`. Supply totals for the probe calls.],
  [Relationship work and paging], [`relatedProbes`, `relatedCacheHits`, `bitmapRows`, `bitmapBytes`, `boundedPages`, `emptyContinuationPages` and `missingRelatedIndex` are optional totals.],
  [Read timing], [`timedReads`, `cpuNs`, `wallNs`. Supply timing totals in nanoseconds. Optional `cpuP95Ns` or `wallP95Ns` is a p95 measured within the trial.],
  [Write traffic], [`writeOps` and `writeBytes`, or use the complete set of `insertBytes`, `deleteBytes`, `rekeyBytes`, and `unrelatedBytes` to derive total bytes. Supply `buildBytes` separately.],
  [Resources], [Optional `syncs`, `peakLuaBytes`, and `peakNativeBytes`.],
  [Catalog compatibility], [`catalog` is `accepted`, `rejected`, or `unchecked`. Use `catalogScope` for the checked environment and `catalogDetail` for an error or supporting observation.],
  [Result parity], [`parity` is `match`, `mismatch`, or `unchecked`. Compare ordered results against the baseline.],
)

Leave unavailable values blank, including measurements for a candidate
rejected before replay. Use zero for a measured zero. Keep operation
mixes and sample conditions matched across each trial pair. The report
shows medians and pairs rows by group and trial against the baseline.
Write deltas require matching write operation counts when supplied.

#pagebreak()
= Offline index upgrade and rollback
Keep the original store intact and take an independently restorable backup. Pause writers and drain reactions. Confirm exclusive ownership. Inventory every collection and verify storage headroom. Verify index changes before publishing them. Collection lookup accepts only a name. Test on disposable copies first.

Use #link("index-rebuild.pdf")[Offline index maintenance] to add, change,
drop or rebuild a secondary index in an existing collection. A separate
workspace can stage the candidate, and the installed index lives in the
source store. The generation workflow below supports primary schema
changes and storage relocation.

To inspect installed definitions, call `index.list(db, "messages")` after
loading `persist.index`. Use `index.check` to verify a named regular index
on tree, mapped, SQLite or LMDB. Pass the returned checkpoint into the next
step until it is nil. Keep exclusive ownership and the same database
generation throughout. Supply a stable `storeId` when continuing after
reopen. Checkpoints are trusted caller-owned state. Review the final
`ok`, `missing`, `unexpected` and `wrongValue` fields before relying on
the index. The maintenance guide describes budgets and stale checkpoints.

For a single collection, open a separate empty destination without a journal, observers or rules. Look up the source collection by name. Create the candidate with the same name and the desired schema on the initial setup, then look it up on resume. Use an immutable, unique, nonsecret source-generation identifier. Persist it with the deployment plan. Keep the source frozen across restarts.

```lua
local step = require("persist.rebuild")
local done, copied = step(oldThreads, newThreads, generation, 20)
-- Yield to the maintenance scheduler between calls.
-- Only a true result permits independent acceptance checks.
```

One call copies up to 100 rows subject to the change cap. A transaction stores the cursor and rows together. Reopen both handles after interruption and call with the same generation. A changed schema, source revision or unrelated destination revision invalidates the checkpoint. The terminal call performs a complete logical verification and count with bounded row memory. Budget time for that full pass. Repeat it after reopening and compare index queries with an independent reference. Revisions are local to the rebuilt store. Discard old drafts and cursors.

The destination contains a private checkpoint and must remain isolated until verified. The helper cannot prove file identity or detect two different inputs given the same generation identifier. Oversized checkpoint metadata may fail provider limits. For a multi-collection database use the existing `persist.migrate` fresh-copy helper with the complete collection list. It restarts from scratch on failure. The phone SQLite VFS permits a single open main file, so use a verified intermediate export or a different source provider. Do not replace an entire profile with a one-collection copy.

Recheck permissions, protection, search, blocking, deletes and redaction. Switch routing only after acceptance. Keep the old store read-only. Before admitting writes, rollback can restore the old routing. Once new writes exist freeze and reconcile them before rolling back. Never reverse a schema change by opening the upgraded store with the old declaration.

#pagebreak()
= RC2 inbox options
Use the RC2 rockspec, including `persist.counts`. No options change existing declarations. Both optimizations are independent. A binary inbox can use either or both.

```lua
local p = require("persist")
local db = p.open(nil, {layout="binary"})
local c = db:collection("threads", {
    slot=1,
    fields={{"account","integer"}, {"archived","boolean"},
            {"activity","integer"}, {"unread","boolean"}},
    indexes={{name="inbox", compact=true,
              fields={"account","archived","activity"}}},
    counts={{unread=true},
            {account=1, archived=false, unread=true}}
})
local unread = c:where("unread",true)
local visible = unread:where("account",1):where("archived",false)
assert(visible:explain().countSlot == 2)
local sub = visible:subscribe(function(e) print(e.new) end,
                              {mode="count"})
c:insert({id=1, account=1, archived=false, activity=42, unread=true})
db:dispatch()
assert(unread:count()==1 and visible:count()==1)
sub:close()
db:close()
```

A compact compound declaration requires the binary layout. Omit the option for the RC1 representation. Either layout on a stock provider accepts one through eight distinct count definitions with one through eight equality fields each. Omit ID. Supply supported typed scalar values. Absent optional fields do not match false. Predicate values are schema metadata. Custom wrappers reject count declarations. A count is exact only for its declared filter set. Field order is immaterial. Additional, repeated or missing predicates, callbacks, projections, limits, ordering, explicit index guarantees and advanced options retain their regular execution semantics. Inspect `countSlot` for the count terminal. Other explain fields describe the ordinary row plan.

Use `local actual = visible:where(function() return true end):count()` to force a verification scan outside a transaction. Compare it with the fast count after migration. A missing vector on an initialized collection, invalid length, negative value or overflow reports `PERSIST.COUNT_STATE`. Stop using that aggregate, reconcile from the authoritative records and rebuild a verified copy. Valid-looking but incorrect values require an independent scan to detect. The storage format uses signed 32-bit counters. An unpopulated collection with no persisted schema starts at zero.

#pagebreak()
= RC3 service integration
Use the matching rockspec. Trusted bundles need failure, the query planner, executor, pagination and policy for these service features, plus the relevant codecs and providers. Keep generation tools in the maintenance VM. See the RC3 handset integration report and `spec/rc3` for executable examples, measurements and the permission contract.

```lua
local p = require("persist")
local opened, db = p.tryOpen(path, {provider="lmdb", mapBytes=16777216})
if not opened then return false, db end
local contacts = db:collection("contacts", {indexes={"name"}})
local ok, response = db:attempt(function()
    local rows, stats = contacts:where("name", name):requireIndex()
        :select({"id","active"}):requireBounded(16)
        :take(12):withStats():toTable()
    return {rows=rows, stats=stats}
end)
db:close()
return ok, response
```

This example uses a disposable unprotected LMDB store. Do not substitute it for a protected phone provider. Configure limits in the trusted host. Forward sanitized descriptors to the service error mapper. A pre-commit capacity abort can be retried after resolving the limit and checking previous workflow steps. Unknown publication requires reopening and reconciliation. The advanced cursor now supports equality projection and bounded execution without seek. Deep pages still need seek. All earlier RC1 and RC2 notes describe their respective releases.

#pagebreak()
= SQLite passthrough add-on
#note[Planned API for the separate `lua-persist-sqlite` package. The example requires a future SQLite provider capability and a host-provisioned relational table.]

```lua
local sql = require("persist.sqlite")
local connection = sql.attach(db)
local rows = connection:query([[
  SELECT id, name, email FROM contacts
  WHERE company = ? AND id > ?
  ORDER BY id LIMIT ?
]], {"Pretty Lit", 0, 50})

for _, row in ipairs(rows) do
    print(row.name, row.email == sql.NULL and "(none)" or row.email)
end
local changed = connection:execute(
    "UPDATE contacts SET email = ? WHERE id = ?", {sql.NULL, 42})
```

A query returns an ordinary Lua array of ordinary tables keyed by result column name. Empty results return `{}`. Alias duplicate columns to unique names. SQL NULL uses `sql.NULL` to preserve fields and parameter positions. Integers and floats retain their Lua numeric types. Reject integers outside the Lua integer range. Return text and blobs as Lua strings and use `sql.blob(bytes)` to bind binary input. Bind values in placeholder order. Use explicit ordering and keyset pagination for predictable windows.

Editing a result table changes only the local copy. Use `execute` for authorized DML and read its affected-row count. Errors raise a sanitized descriptor. Exceeding the host result budget fails the query without returning a partial list. Close the owning database to invalidate the attachment.

Here `contacts` is an actual SQL table. Creating a LuaPersist collection with that name does not create a relational table. Managed data remains accessible through the collection API. SQL writes do not trigger LuaPersist observers.

#pagebreak()
= Controlling the native page cache
Tree and mapped providers start with 16 pages. Larger limits are opt-in and apply after open verification. Use multiples of 16 from 16 through 2048. These limits count 4096-byte logical pages. Include metadata and other consumers in the memory budget.

```lua
-- opts already contains the application's approved storage settings.
opts.cachePages = 256
local db = persist.open(path, opts)
local before = db:cacheStats()
-- Run a bounded application read here.
local after = db:cacheStats()
print(after.hits - before.hits, after.reads - before.reads)
print(after.cachePages, after.cacheLimit, after.cacheBytes)

db:cacheLimit(64)       -- release surplus capacity now
db:cacheLimit(16, true) -- also wipe remaining cached pages
db:cacheLimit(256)      -- permit later growth on demand
db:close()
```

The owner calls `cacheLimit` between transactions outside dispatch. A lower limit frees whole surplus blocks. Increasing a limit allocates nothing immediately. The optional boolean requests a complete cache purge. A purged cache can refill on subsequent reads. Close and revoke access separately when locking. Lua values already returned to consumers survive a purge.

`cacheStats()` returns a detached table. Hits, reads, evictions and growthFailures are cumulative since open. Reads count requests that reached the storage layer. Evictions count replacements. `cacheBytes` includes slots and their sparse offsets. `nativeBytes` and `nativePeak` measure requested live and high-water owner allocations, including cache, dirty pages, frames and LZ4. Exclude Lua, library internals, stack and allocator overhead when comparing these counters. Provision those costs separately.

Invalid limits, invalid purge values, unsupported providers and overlapping operations report `PERSIST.CACHE_LIMIT`, `PERSIST.CACHE_PURGE`, `PERSIST.CACHE_PROVIDER` and `PERSIST.BUSY` respectively. An optional expansion failure increments the counter and leaves existing capacity usable. A board can decline every expansion without changing the file format.

#pagebreak()
= Handset integration after RC3
Use the accompanying `handoff.typ` report for key-provider callback requirements, recovery evidence, failure codes and benchmark methodology. This example uses current lookup syntax and assumes provisioning already created the receipts collection.

```lua
local ok, db = persist.tryOpen(path, {
    provider = "tree", layout = "binary", compression = "lz4",
    encryption = {keyRef = assert(issuedReference)}
})
if not ok then return false, db end
local limits = db:capabilities().limits
local c = db:collection("receipts")
local plan = c:preflight(largestExpectedRow)
if not plan.fits then
    db:close()
    return false, plan.code
end
local saved, result = db:attempt(function()
    return db:transaction(function()
        local id = c:where("receipt", incoming.receipt)
            :requireIndex():requireBounded(1):select("id"):first()
        if id then return id end
        c:insert(incoming)
        return incoming.id
    end)
end)
db:close()
return saved, result
```
The host supplies an opaque reference bound to device, profile, generation and epoch. It retains the issuer context through close. Pause work on lock, close the database and invalidate application copies. A revoked owner cannot be reactivated. Keep file keys confined to synthetic test builds.

Use representative worst-case encoded values in preflight. Include optional data and worst-case escaping. Check actual transaction outcomes independently. If a failure reports `reconcile`, reopen and inspect durable state before deciding whether to retry. The sanitized `code` and `cause` explain a known reason without changing commit certainty.

Advanced writer queries require indexed equality plus a positive visit budget. Scalar or field-list projections can observe pending writes. A failed bounded visit aborts the writer even when caught. Leave range, ordered and paged queries outside the writer. Protected providers still enforce their per-operation policy.

#pagebreak()
= Opening a multi-gigabyte native database
Encrypted native opens use LPS3. The prior `largeVolume=true` setting remains valid. An explicit false is rejected for encrypted opens. LPS3 requires a native tree and encryption. Use the host-issued key reference for deployed data.

```lua
local options = {
    provider = "tree", layout = "binary",
    compression = "lz4", encryption = {keyRef = assert(keyRef)},
    cachePages = 64, mergeLeaves = true, trimBytes = 65536
}
local ok, db = persist.tryOpen(path, options)
if not ok then return false, db end
local limits = db:capabilities().limits
assert(limits.largeVolume and limits.unitBytes == 512)
local bytes = db:space()
print(bytes.metadataBytes, bytes.liveBytes, bytes.previousBytes)
db:close()
```
The file adapter requires at least 64-bit file offsets. On NuttX use `CONFIG_FS_LARGEFILE=y` and verify the filesystem and block driver. The separate SDK study simulator enables this setting. Fixed media require a dedicated 512-byte-sector partition provisioned once with `tree_open_large`. Existing media must open with create disabled. Omit trimBytes on fixed media. The SDK never autoformats an existing partition.

The optional file ceiling is a multiple of 512 bytes between 40 KiB and 3 GiB inclusive. Leave headroom for both committed generations, metadata, contiguous allocations and the next transaction. Check `limitBytes` for the configured limit. Track `metadataBytes` separately from payload. Tail bytes overlap reusable capacity. A smaller cache does not raise the dirty-page limit. The 16-page default and 256-page example are memory policies independent of the volume ceiling.

Use offline verified generation copy to migrate. Quiesce writers, choose a new destination and distinct key generation, copy every collection in bounded batches, verify links and records, then activate through the host. Keep the original until activation is durable. Changing an option on an old file cannot migrate it. LPS3 supports merge-on-delete and safe tail trimming. Call `db:compactStep(4)` once per idle interval until it returns true. A later commit permits a fresh pass. Each call can write and synchronize data.

= Trusted service access
See `docs/access.typ` for policy callbacks, operation coverage, bounded request lifetime, transaction certainty and examples. Keep connection ownership and authorization in the trusted service. Use `owner:request(binding, fn)` to isolate sequential principals.

== Moving an earlier encrypted store
Quiesce the service and drain reaction work. Choose distinct file paths or partitions and independent key generations. Use the original record layout and codecs for the reader. Register every collection on both handles, including any relationships, declared indexes and counts. The following example uses a single collection.

```lua
local src = persist.open(oldPath, {
    provider="tree", layout="binary", compression="lz4",
    encryption={keyRef=oldRef}, legacySource=true
})
local dst = persist.open(newPath, {
    provider="tree", layout="binary", compression="lz4",
    encryption={keyRef=newRef}
})
src:collection("items")
-- On initial setup. On resume, use dst:collection("items").
dst:create("items", schema)
local copy = require("persist.upgrade")
repeat
    local done, total = copy(src, dst, {"items"}, migrationId,
                             25, verifyLinks)
until done
dst:close()
src:close()
```

Supply `verifyLinks(name, row, collections)` returning true only for valid references. Persist a unique migrationId with the source and target identities at the host. Each call copies one batch or verifies the entire catalog. On interruption reopen both owners, look up their existing collections, and pass the same migrationId. Handle errors by retaining the active source. Verify the reopened destination before host activation. Invalidate old row revisions and page tokens. Retire old data only after the host can recover the activation record. The helper refuses an omitted stored collection. It never activates or erases either generation.

= Direct native calls
Supply a live exclusive Tree handle and valid buffer lifetimes. Initialize Item.n to 0 through 256 bytes for a lookup, insert or deletion. A put also requires Item.m from 0 through 1728. A delete ignores the value. Use 0 or 1 for boolean flags. Exact tree_find uses direction 0 and strict 0. Ordered predecessor and successor use directions -1 and 1, respectively. Strict excludes an exact match. A negative result is an error. Abort a writer after a rejected edit. Reconcile an unknown publication before retry.

Zero-initialize TreeCursor. Provide the initial key on the first tree_next call. Continue with the same owner, direction and read transaction. Treat cursor state as opaque. A result of 1 supplies an item, 0 signals completion and a negative status signals failure. The SDK checks bounds and cell boundaries. Callers remain responsible for valid object lifetimes, stable cursors and serialized access.

See `qualification.typ` for candidate and rollback digests, activation steps, the exact request failure matrix and cancellation limits. See `tuning.typ` for performance and reproduction.

= Checked shutdown of an inactive native store
Use this operation on the storage worker after finishing transactions and draining volatile reactions. It is available on the direct database and the trusted policy owner. A request proxy has no shutdown authority. Check support before starting an installation that depends on it.

```lua
local function finishStage(owner)
    if not owner:capabilities().syncAndClose then
        return false, "unsupported"
    end
    local accepted, ok, bits = pcall(owner.syncAndClose, owner)
    if not accepted then
        -- Rejected before I/O. Resolve the cause or release the owner.
        return false, "rejected", ok
    end
    -- The handle is consumed on both returned outcomes.
    if not ok then return false, "storage", bits end
    return true
end
```

Only `true, 0` from `syncAndClose()` means every applicable step succeeded. On `false, bits` test each bit independently. Bit 1 indicates failed file sync or device flush, bit 2 failed unmap and bit 4 failed file close. For example, 5 reports both sync and descriptor failures. Never retry the descriptor. Preserve the source and withhold publication. Reopen a known inactive destination and repeat verification before considering activation. Check vaults and directory persistence separately.

A busy owner raises `PERSIST.BUSY`. Pending volatile work raises `PERSIST.PENDING`. An uncertain owner raises `PERSIST.RECOVERY_REQUIRED` and a revoked key raises `PERSIST.DENIED`. Use ordinary close for cleanup and reconcile from a fresh open when required. Unsupported providers, legacy sources and older native modules lack the capability. The current Lua wrapper rejects them with `PERSIST.CLOSE_PROVIDER`. Existing `close()` remains best effort.

For C, pass the address of the owning pointer to `tree_sync_close`. A negative status preserves the pointer. Check `LP_CLOSE_BUSY`, `LP_CLOSE_DENIED` or `LP_CLOSE_RECOVERY`. A nonnegative result clears the pointer and uses the flags `LP_CLOSE_SYNC`, `LP_CLOSE_UNMAP` and `LP_CLOSE_FD`. Zero indicates success. Invalidate all aliases and cursors.

= Bulk security regression checks

Run `make security04` for the Standard, Private, Sensitive and Secret access checks.
Run `make verify` for the full host suite with encrypted spill recovery and a fresh CycloneDX inventory.
Use `make sbom` to rebuild that inventory alone and `make sbom-check` to compare it to the current build.
See `docs/security04.typ` for the allowed operations, OWASP references and offline schema validation.

= Sensitive record lifetimes

Rebuild the host with the current `native/sensitive.h` before using the expanded usage report.
Run `make sensitive-check` for allocator invariants, encrypted combined-session regressions and sustained requests.
Run `make sensitive-qualify` for CPU, tail latency and allocation measurements across arena sizes.
See `docs/sensitive04.typ` for the tested workloads, memory accounting and host limits.
A returned table owns its own Lua values. Purging the page cache, closing the store, revoking the key or collecting garbage cannot recall a row that callers still hold. Limit projections, avoid retained query results for sensitive views, cancel pending deliveries and clear application references on lock. Avoid passing secret values to logs or generic observers. Keep operations on key material in the trusted provider.

Pass `security="standard"` to `persist.open` to select the existing SDK behavior explicitly. Encryption, access policy and cache size retain their own configuration. Omitting `security` preserves the behavior of existing callers. The owner reports `capabilities().securityProfile`. A trusted host can opt into `security="private"` with an encrypted LPS3 tree, an opaque key reference, a live-grant policy and a trusted `privateCollections` schema and projection map. Private requests expose projected point and batch reads, explicitly configured bounded indexed ordering, and allowlisted insert and revision-checked update or delete. See `private-mode.typ` for the interface, metadata policy and host responsibilities. Unsupported security configurations report `PERSIST.SECURITY_UNAVAILABLE`. Unknown or malformed profiles report `PERSIST.SECURITY_PROFILE`. The host can create a Sensitive session with the optional native runtime, an aligned bounded region and a trusted operation dispatcher. See `sensitive-mode.typ` for collector selection, warnings and the retirement contract. A host may also expose Secret operations through a qualified provider. See `secret-mode.typ` for that interface.

See `docs/memory-security-review.typ` for measured clearing costs, cache policy and the dedicated Lua state design. See `docs/roadmap.typ` for sequencing.

The current native `cacheLimit(pages,true)` clears cached pages, frame wire, plaintext, scratch and LZ4 state. The previous SDK cleared only cached pages on explicit purge. Neither operation revokes an application reference. Earlier experimental measurements are in `memory-hardening.typ`. For the implemented configuration and costs see `ram32.typ`.

== Trusted lock and revocation
Use the owner returned by `persist.open(path, {policy=guard, ...})`. The handset or service invalidates its own authority generation and schedules `owner:retire()` on the owner’s serialized worker, even if there are no client requests. Retire an owner once per authority lifetime. Unlock creates a new owner after successful cleanup and any required reconciliation.

```lua
-- Run on the serialized storage worker after invalidating the grant.
local ok, status = owner:retire()
if not status.closed then
    -- Keep admission closed. Retry on the worker when the operation unwinds.
elseif status.reconcile then
    -- Reconcile storage state before reopening for the next authority.
elseif ok and status.checked then
    -- The old owner has been released and checked shutdown succeeded.
end
```

Retirement fences request admission immediately. When called during an active request it returns `BUSY`, suppresses delivery, and retries cleanup as the request unwinds. The caller can call retire again to inspect the outcome. Responses report whether the handle was consumed (`closed`), whether checked shutdown ran (`checked`), a stable `code`, native close `flags`, and whether storage recovery is needed (`reconcile`). Reconciliation is monotonic: an uncertain commit or a committed-but-undelivered mutation keeps `reconcile=true` through ordinary close, checked close, and every retirement retry, including an already-closed owner. A consumed owner must be reopened to resume. An unchecked teardown can release memory after a revoked key or an uncertain commit. It provides no new durability evidence. The service owns reconciliation and must suppress UI or transport delivery from stale generations. A Lua row previously returned to a caller remains readable there.

The request proxy has no retire method. Discover support through `owner:capabilities().policy.retire`. Run `spec/sdk/retire.lua` and the host recovery suite to exercise idle cleanup and the encrypted pool.

= Internal SRAM build
Compile both native translation units with `LP_FRAMES`, `LP_INTERNAL_RAM32` and consistent LZ4 configuration. The tests used `LZ4_MEMORY_USAGE=12` in both the SDK and LZ4. Use an authorized key reference for deployment. Omit `LP_PLATFORM_ALLOCATOR`. Provide a dedicated internal SRAM region for `.lp_internal` with 512-byte alignment, at least 384 KiB and exclusive end symbols `__lp_sram_start` and `__lp_sram_end`. Adapt the synthetic linker example in `spec/ram32/link.ld` to the verified board map. Exclude this region from the heap, stacks and DMA buffers. Check the link map and hardware access controls. The address guard trusts the linker. Never define `LP_RAM32_HOST_TEST` in firmware. It bypasses the linker check in host tests and the isolated simulator.

```lua
local p = require("persist")
local d = p.open(path, {
    provider="tree", layout="binary", compression="lz4",
    encryption={keyRef=reference}, cachePages=32
})
assert(d:capabilities().limits.dirtyPages == 34)
-- Stop new work, drain volatile jobs and retire application views first.
d:cacheLimit(32, true)
local ok, failures = d:syncAndClose()
assert(ok, failures)
```

The build selects a single encrypted LZ4 LPS3 native owner. The pool starts at 16 pages and can grow to 32. Omit the per-open setting for the 32-page ceiling. A value above 32 raises `PERSIST.CACHE_LIMIT`. A second native owner or invalid pool range fails allocation. Unsupported native formats and custom allocators fail admission. Choose the general build for multi-owner migration or legacy reads. SQLite and LMDB manage their own memory outside this pool.

Scope writes to at most 34 dirty pages including index and metadata changes. This is a page budget, independent of row count. On `PERSIST.DIRTY_LIMIT` roll back the transaction, inspect the outcome and reduce the batch only when separate commits preserve application invariants. A purge releases extra cache pages and clears working buffers while leaving the owner usable. Revocation triggers cleanup when detected. Checked shutdown also wipes the full pool. Ordinary Lua references, callback results, stack locals, crypto libraries and graphics buffers have independent lifetimes.

== Branch-aware eviction
The internal SRAM build now prefers retaining branch pages during scattered reads. A periodic CLOCK pass allows older branches to be evicted. Rebuild with the same flags to use it. The general build and public methods are unchanged. Setting `cachePages=32` on the general build selects a ceiling only. Use the same authorization, lock and shutdown handling regardless of eviction policy.

A service request ending or returning `DENIED` does not establish that pages were erased. Block further delivery, clear views, invalidate authority and retire the owner on the serialized worker after work has quiesced. The policy owner can close directly. It does not expose `cacheLimit` outside a request. After key revocation, checked sync-and-close may reject before consuming the owner. Use ordinary close for cleanup if necessary, preserve any uncertain state and withhold publication. Never depend on an already revoked client grant to perform cleanup. A held result table remains accessible after this sequence.

See `branch-cache.typ` for measured tradeoffs and the outstanding hardening review.

#pagebreak()
= Verified offline maintenance
Use `persist.maintenance` for a frozen single-collection replacement. The existing
`persist.rebuild` and `persist.generation` contracts remain available. The new
API alternates handles, including on a single-owner RAM32 pool.

Each factory returns a database, its declared collection and a stable nonsecret
store identity. The host must establish distinct backing stores, exclusive
ownership, a frozen source, current authorization and an immutable generation.
Identity strings are host attestations. They cannot establish physical identity.
Factories must close a handle if declaration fails. Use protected storage and
keys for both stores and preserve the original throughout.

```lua
local m = require("persist.maintenance")
local budget = {
    rows = 20, visits = 100, bytes = 262144,
    reserve = function(phase)
        return hostReservationStillValid(phase)
    end
}
local result = m.step(openFrozenSource, openCandidate,
    sourceGeneration, budget, validateLinks)
-- Schedule another step until result.verified is true.
```

Reserve space before starting for the source, candidate, provider overhead,
checkpoints and any journal or backup. The trusted reservation callback must
confirm that the reservation and enforced storage limit remain valid before
each candidate commit. A false result stops the step. The SDK cannot reserve
filesystem space or guarantee a hard disk quota itself. Reject journalled,
custom, protected-policy and multi-collection stores in this release. Do not
weaken protection to participate. Stock providers must support seek and
reopening. Memory-only stores are rejected. File and SQLite providers may
allocate more than the logical budget; use native RAM32 for its fixed pool.

Rows and encoded key/value visits are bounded per step. A single row and all
its index entries must fit the visit and byte limits or the step raises
`PERSIST.OVERSIZED`. Schema, checkpoint and provider bookkeeping have additional
overhead. The byte budget measures logical encoded data, including derived
entries, and is not a Lua heap or physical I/O limit. Link validation must be a
trusted bounded read-only function returning true. It receives the row, phase,
candidate collection and remaining visit and byte budgets. Return true plus
additional visits and bytes consumed when performing link reads. Return nil,
"budget" to defer a row to the next step when the remaining budget is too small.
The validator
must honor these limits before reading. It must verify the
application's relevant links and tombstones or explicitly establish that none
apply. This single-collection API cannot validate external stores atomically.

Copy and checkpoint commit together. Audit checkpoints advance after read-only
checks. Reopen on each step and repeat the audit before a verified outcome.
If a commit acknowledgement is lost, reopen and use the durable marker.
Stop on a close, authorization or verification failure. A changed revision,
identity or declaration invalidates continuation. The source remains
authoritative. The host may discard an isolated failed candidate after
investigation. The host owns publication, durable pointer changes and retirement.

For a read-only check, call `m.audit(source, target, generation, budget, links,
checkpoint)` repeatedly. It returns completion and a caller-owned checkpoint.
Keep the checkpoint trusted and bind it to the same frozen stores. This call
never writes either store. Audit checkpoints contain keys and schema metadata
and require the same protection as the stores.

= Measure index cost

Use identical encrypted copies, cache limits and transaction boundaries.
For each copy, record the counters immediately before and after the same
operation. Account for the offline build separately. Keep insert, delete,
changes to indexed values and unrelated edits in separate trials.

```lua
local before = db:cacheStats()
people:update(id, {email = nextEmail})
local after = db:cacheStats()
print(after.bytes - before.bytes, after.syncs - before.syncs)
```

The extra bytes for one index equal the indexed trial's byte delta minus
the control's byte delta. Divide by the control delta for the relative
increase when it is nonzero. Do the same for syncs. Use measured paired
trials for tuner replay. Recheck expensive read shapes through the
application's normal permission checks.

`bytes` counts successful writes requested from native storage.
`frameBytes` and `metadataBytes` describe page and bookkeeping traffic.
`spillBytes` is a subset of page traffic. Never add it again to the total.
`frameWrites`, `metadataReads`, `metadataWrites` and `dirtySpills` count
operations. `spillRewrites` counts retirements of unpublished extents,
including those that stayed in RAM. `bufferedSpills`, `bufferedReads`
and `elidedSpills` count buffered frames, reads of those frames and
frames discarded before a storage write. A later flush can still write
a buffered frame. `nativePeak` and `peakPages` are high-water marks.
Measure device programs and erasures separately.

Use `make benchmark-indexed` for timed host trials. Run again with
`INDEX_ARGS=--traffic` for SQLite VFS instrumentation and atomic delete.
Supply repeated `--arm label=/path/to/built/sdk` options through
`INDEX_ARGS` for side-by-side builds. Each invocation creates its own
results directory below `build/benchmarks`.

#include "deploy07.typ"

== Build-server measurements
See #link("build-server.pdf")[the build-server guide] for the 100,000-row update, tagged comparisons and restartable large workloads.

== Checking 100-row inserts
The historical #raw("create100") workload uses four transactions of 25
ordinary #raw("insert") calls and a fixed ID permutation. It times three
groups in each fresh process. For a longer comparison of the same pattern,
use #raw("benchmarks/pquery-suites/lookup/bench.py --tests insert") with a
matched fixture bundle. This runs 32 groups per process. Compare engines
separately and keep these samples separate from the historical totals.
