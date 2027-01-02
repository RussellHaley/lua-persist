#import "style.typ": *
#show: template.with("Lua API reference", version: "0.8.0")
#let methods(..rows) = table(
  columns: (2.45in, 1fr),
  table.header([*Call*], [*Result and behavior*]),
  ..rows.pos(),
)

= LuaPersist API reference

For Lua 5.4 and 5.5. Load `local persist = require("persist")`. Here `db` is a database, `c` a collection and `q` a query. Collections also support the query methods. Calls raise errors unless the return contract specifies otherwise. Treat revisions, job IDs, and page tokens as opaque.

== Open and close

#methods(
  [`persist.open(path, opts)`], [Returns an open database or a restricted owner for the selected security profile. Options are optional.],
  [`persist.tryOpen(path, opts)`], [Returns `true, owner` on success or `false, failure` with a structured error.],
  [`db:create(name, opts)`], [Creates a collection and commits its schema immediately, even when empty. Omit options for a classic collection without indexes. Existing names raise `PERSIST.COLLECTION_EXISTS`. Use a trusted writable owner outside an active transaction.],
  [`db:collection(name)`], [Loads an existing collection from the stored schema without writing. A missing name raises `PERSIST.UNKNOWN_COLLECTION` on an ordinary owner. Extra arguments raise `PERSIST.COLLECTION_OPTIONS`. Restricted requests can deny the lookup.],
  [`db:capabilities()`], [Returns provider, layout, security profile, and feature flags. Test required capabilities before using provider-specific methods.],
  [`db:close()`], [Closes the owner and subscriptions. Drain pending volatile reactions first.],
  [`db:syncAndClose()`], [Checked close for an eligible native owner. Returns `true, 0` on success or `false, flags` for failed sync (1), unmap (2), or close (4). A returned result consumes the handle. A raised rejection leaves ownership intact.],
)

#table(
  columns: (1.25in, 1fr),
  table.header([*Provider*], [*Availability*]),
  [`memory`], [Default without a path. Volatile.],
  [`file`], [Default with a path. Portable file snapshots, with memory costs that can grow with the store.],
  [`tree` / `mapped`], [PTree with file or memory-mapped access. Compression and encryption require a compatible framed `tree` build. Check mapping support on the target.],
  [`sqlite` / `lmdb`], [Native adapters. Use provider-specific sizing and memory settings. `mapBytes` applies to LMDB and eligible custom providers.],
)

See the #link("diagrams.pdf")[provider diagrams]. Options include `layout` (`classic` or `binary`), `scope`, `journal`, `compactJournal`, `notifications`, and the provider options in the #link("https://github.com/WinLua/lua-persist/blob/v0.8.0/docs/developer.typ")[developer guide]. For an encrypted native tree use a trusted `encryption.keyRef` in deployment. The `keyFile` option is for supported host builds. Never reuse a test key in deployment. Restricted profiles have additional admission rules.

#pagebreak()
= Persist Query by example

*Persist Query* (PQuery or pq) is available on collections. Run this example as one script on a fresh database. Ada has two messages. Kai has none. Message 12 has no known sender.

```lua
local db = require("persist").open()
local contacts = db:create("contacts")
local messages = db:create("messages", {indexes={"contactId","stamp"}})
local notices = db:create("notices")

contacts:insert{id=1, name="Ada", city="Calgary"}
contacts:insert{id=2, name="Kai", city="Edmonton"}
messages:insert{id=10, contactId=1, stamp=30, unread=true}
messages:insert{id=11, contactId=1, stamp=40, unread=false}
messages:insert{id=12, contactId=9, stamp=50, unread=true}

local localPeople = contacts:where("city", "Calgary")
local eligible = messages:where("contactId", localPeople):where("unread", true)
assert(eligible:first().id == 10)
assert(contacts:whereNot("id", messages, "contactId"):first().id == 2)
assert(messages:whereNot("contactId", contacts):first().id == 12)

local paired = contacts:leftJoin(messages, "id", "contactId")
    :select(function(c, m)
        return {name=c.name, message=m and m.id}
    end):toArray()
assert(#paired == 3) -- Two rows for Ada, one for Kai.

local newest = eligible:orderByDescending("stamp")
local first = newest:page(20, {maxCandidates=2})
assert(#first.rows == 0 and first.next)
local second = newest:after(first.next):page(20, {maxCandidates=2})
assert(second.rows[1].id == 10)

local senders = messages:distinct("contactId")
local known = contacts:select("id")
assert(senders:except(known):first() == 9)
assert(messages:countBy("contactId")[1] == 2)

assert(messages:updateMany(eligible, {priority="high"}) == 1)
assert(notices:insertMany(function(m)
    return {id=m.id, contactId=m.contactId}
end):from(eligible):execute() == 1)
assert(notices:deleteMany():where("id", 10):execute() == 1)
db:close()
```

The first page examined messages 12 and 11. Neither qualified. Its token resumes at message 10. The saved filter can still be used for a write because ordering was applied to a separate query.

#pagebreak()
= Working with collections
== Offline secondary index maintenance

Load `require("persist.index")` in an exclusive Standard maintenance
process. See #link("index-rebuild.pdf")[Offline index maintenance].

#methods(
  [`index.start(db, request)`], [Starts one offline operation. Native `preflight = true` scans in steps before creating a durable job. Native `adaptive = true` adjusts checkpoint sizes within your budget. Supply `operation`, `collection` and `name`. Add and change also take a `definition`. Optional `workspace` is an empty native database handle or a function that opens it. `maxGrowthBytes` and `workspaceMaxGrowthBytes` limit file growth. Supply optional `onProgress` and `onError` callbacks.],
  [`index.status(db)`], [Returns owner-local preflight progress, durable job progress or `nil`.],
  [`index.step(db, budget, opts)`], [Advances a preflight scan or durable checkpoint. Set `rows` and `bytes` in the budget. On reopen supply the workspace, callbacks and desired adaptive setting in `opts`. Check `done` and `paused`.],
  [`index.cancel(db, opts)`], [Releases an unfinished preflight immediately or schedules candidate cleanup before publication. Continue stepping until `done`.],
)

== Records and drafts

IDs are strings or signed 32-bit integers. Records are plain tables. Declare secondary indexes with `indexes = {"field"}`. Binary collections may use `slot`, `fields`, `codec`, and covering indexes. Indexed fields require valid scalar values. Create collections before entering a transaction. Existing collections can be looked up inside the transaction.

#methods(
  [`c:get(id)`], [Returns a detached record or `nil` if absent.],
  [`c:getWithRevision(id)`], [Returns a detached record and its revision, or no record if absent.],
  [`c:getMany(ids, opts)`], [Accepts up to 256 IDs. Returns entries with `id`, `found`, and `value`, preserving input order and duplicates. `stats = true` requests a second return value on the Standard surface.],
  [`c:insert(row)`], [Inserts a row with its `id` and returns the revision. Existing IDs raise `PERSIST.DUPLICATE`.],
  [`c:update(id, patch)`], [Applies the supplied top-level fields and returns the revision. An absent row raises `PERSIST.MISSING`. To remove a field, edit a draft and assign `nil`.],
  [`c:updateIf(id, patch, rev)`], [Applies a patch only at the expected revision. A mismatch raises `PERSIST.CONFLICT`. Returns the resulting revision on the Standard surface.],
  [`c:delete(id)` / `c:deleteIf(id, rev)`], [Deletes a row and returns true. Conditional deletion requires a matching revision.],
  [`c:edit(id)`], [Returns an editable draft created outside a transaction.],
  [`persist.isDirty(draft)`], [Reports whether the draft differs from its saved state.],
  [`persist.revert(draft)`], [Restores the last saved state in the draft.],
  [`persist.save(draft)`], [Writes using the draft's expected revision. Returns the revision. A save staged in a transaction updates the draft baseline after commit. A rollback leaves the edits dirty.],
)

== Queries

Query methods compose without fetching rows. A terminal method evaluates the query. Use an indexed order for bounded windows and paging.

#methods(
  [`q:where(field, value)` / `q:where(fn)`], [Adds an equality condition or a Lua predicate. `filter` is an alias. For unordered declarative equalities, an exact `id` takes priority in either clause order. All conditions must match.],
  [`q:startsWith(field, prefix)`], [Adds a string-prefix range.],
  [`q:between(field, a, b, opts)`], [Adds a range. The endpoints are inclusive by default. Use `includeLow` and `includeHigh` to exclude either end.],
  [`q:orderBy(field)` / `q:orderByDescending(field)`], [Sets the primary ordering. With an indexed scalar equality, `readings:where("deviceId", 1):orderBy("id")` can seek to that device and return its readings in ID order. Check `explain().index` for the chosen index and `explain().ordering` for the result order.],
  [`q:thenBy(field)` / `q:thenByDescending(field)`], [Adds a tie-break field after an explicit order. Compound orders require an appropriate index.],
  [`q:select(fieldOrFieldsOrFn)`], [Projects a field, a field list, or a function result. `map` is an alias.],
  [`q:take(n)`], [Limits the number of results to a non-negative integer.],
  [`q:requireIndex()`], [Rejects a plan that cannot meet its index requirement.],
  [`q:requireBounded(n)`], [Limits candidate visits. Execution may raise `PERSIST.BUDGET`.],
  [`q:withStats()` / `q:explain()`], [Requests execution statistics from supporting terminals, or returns a plan without fetching rows, respectively.],
  [`q:each(fn)`], [Calls `fn(value, id)` in query order. Return false to stop. Returns the number visited and optional statistics.],
  [`q:toTable()` / `q:first()`], [Returns a result array with optional statistics, or the first result or `nil`, respectively.],
  [`q:count()` / `q:any()`], [Returns the result count or whether a result exists.],
  [`q:page(n)`], [Returns `rows`, optional `stats`, and opaque `next` or `previous` tokens when available. Page sizes are 1–128. Use an indexed, pageable query without `take`.],
  [`q:after(token)` / `q:before(token)`], [Continues the same query at a page boundary. Rebuild a page after the underlying revision changes.],
)

== Persist Query relationships and absence

These read operations target trusted Standard handles. A related collection must belong to the same handle. A related query may add field equalities. Callbacks, projections, sorting, limits and nested relationships on the related side raise `PERSIST.PLAN`. Subscriptions, streams and ordinary reads inside a writer exclude these filters. Atomic bulk writes can evaluate them directly through the writer.

#methods(
  [`q:where(field, related, right)`], [Keep each outer record with at least one match. Omit `right` to match the related ID. Other keys require a fully constrained index prefix.],
  [`q:whereNot(field, related, right)`], [Keep records with no matching related row. Missing local fields qualify. Invalid keys and read errors propagate. Integer and string keys remain distinct.],
  [`q:whereNot(field, value)` / `q:whereNot(fn)`], [Keep a different or missing value, or a row for which the predicate returns false or nil. Callback predicates cannot be paged.],
  [`q:toArray()`], [Alias for `toTable()`. Both materialize all matches unless the query has a limit.],
  [`q:page(n, {maxCandidates=k})`], [Forward only. Stop after n matches or k candidate visits, whichever comes first. Use positive integers and resume with `after` and another bounded page. An empty page can have a next token.],
)
The plan lists each related index, strategy (`get` or `seek`) and negation flag in `related`. With `withStats()`, inspect `visited`, `returned`, `relatedProbes` (including misses) and `relatedCacheHits`. A visit budget limits logical candidates. It does not cap physical I/O or result bytes.

A plan describes the starting indexes. Execution can additionally report `indexChecks` for related emptiness checks, `sampled` for density samples and `primaryScan` when a tree count switches to primary traversal. `bitmapRows` counts membership records examined and `bitmapBytes` counts only the packed words. A covered read can reduce `primaryFetches` to zero.

PTree is the native engine selected by `provider="tree"`. An eligible binary time window can report a related `membership` index and an execution count in `membershipProbes`. A plan with `deferredPrimary` checks filters in the cover and retrieves the primary for returned rows. A plan with `covering` can return the projected fields directly. `primaryFetches` counts outer primary lookups separately from related probes.

=== Joins and collection operations

Use one trusted Standard handle without a policy or provider key checks. These reads run outside a writer. Each input must come from the same database.

#methods(
  [`q:join(right, field, key)`], [Emit one result per matching pair. Read `field` from the first row, including in chained joins. Match the right ID by default or specify a single-field secondary index as `key`.],
  [`q:leftJoin(right, field, key)`], [Also emit unmatched left rows, using `nil` for the missing input.],
  [`q:crossJoin(right)`], [Visit every combination of both inputs. Limit the output and budget the visits.],
  [`joined:select(fn)`], [Pass each input row to `fn` in join order. Return a non-nil value. Without projection, each result is an array with `n` recording the number of slots, including missing rows.],
)
Filter each input before joining. Leave projections and page anchors off both inputs. A keyed right input cannot request order, range, limit or a separate budget. Finish chaining joins before projecting or limiting pairs. On the joined query, `take(n)` caps results and `requireBounded(k)` counts candidates on both sides. Use `each(fn)` for incremental delivery, `toArray()` for a list, or `count()` for the pair count. Joined queries also support `first`, `any`, `explain`, `withStats`, grouping and scalar reductions. Use `select` to name the fields you want to aggregate. A projecting join cannot be paged.

#methods(
  [`q:sum(field)`], [Add finite numbers. Empty input returns zero. Overflow raises an error. Omit the field for a scalar projection.],
  [`q:min(field)` / `q:max(field)`], [Compare scalars of one type. Empty input returns `nil`. Omit the field for a scalar projection.],
  [`q:all(fn)`], [Test `fn(value, id)` until it fails. Returns true on empty input.],
  [`q:reduce(seed, fn)`], [Pass `fn(accumulator, value, id)` each result in order. Return a non-nil accumulator.],
  [`q:groupBy(field)` / `q:countBy(field)`], [Return a table keyed by field value. Each entry holds the rows in query order or their count.],
  [`q:eachCountBy(field, fn)`], [Visit `fn(key, count)` in ascending key order. Return false to stop. Returns the number of groups delivered.],
  [`q:distinct(field)`], [Return an ordered set of unique scalar values. Omit the field after projecting a scalar.],
  [`set:union(other)`, `set:intersect(other)`, `set:except(other)`], [Combine with a scalar query or set. Keep values from either input, from both, or only from the first, respectively.],
)
Set operations are lazy. Finish with `each`, `toTable`, `toArray`, `first`, `count`, `any` or a scalar aggregate. Use `take` to limit output and `requireBounded` to share a visit budget across inputs. Keys cannot be `nil`. Scalar sets sort false, numbers, byte strings and true in that order. Ordered index traversal can stream distinct values and grouped counts. Other inputs may retain all distinct keys.

Use `withStats()` before `countBy`, `eachCountBy` or a set terminal to check `indexOnly`, `primaryFetches` and `decodedBytes`. Where available, `indexSeeks` counts positioning operations, including empty probes. `visited` counts examined candidates, including repeated entries. For a compact binary collection with an indexed integer field and a compound index on that field followed by a boolean, an eligible filtered count or same-collection set difference can read the keys alone. This does not change which records match or how an explicit visit budget is enforced.

#note[*Index requirements.* An implicit grouping or distinct order cannot satisfy a missing index requirement on the original input. If you intend to traverse an indexed field, order explicitly before calling `requireIndex()`.]

== LP Tuner

Use `local tuner = require("persist.tuner")` from the full package. Create `local profile = tuner.new()` and pass the profile in
`persist.open(path, {tuner = profile})` on a trusted Standard handle.

#methods(
  [`tuner.new(opts)`], [Creates a bounded in-memory workload collector. Defaults are 128 query shapes, 32 write collections and 3 executions per recommendation. Configure them with `maxShapes`, `maxCollections` and `minExecutions`.],
  [`profile:snapshot()`], [Returns detached query, transaction and collection write summaries plus capacity counters. PQuery adds related lookup, bounded page and missing related-index counters.],
  [`tuner.queryAdvice(q)`], [Inspects a valid unordered declarative equality query. Returns the current plan, distinct existing-index alternatives and an eligible compound candidate. Replay the queries to compare costs.],
  [`profile:recommend(opts)`], [Returns ranked secondary-index candidates. Missing relationship indexes are proposed on the related collection. Candidates start with status `"needs replay"`. Optional `policy` and `replay` inputs score matched read and write trials and report the write-budget decision.],
  [`profile:reset()`], [Starts a new collection window with the same limits.],
)

See the #link("tuner.pdf")[LP Tuner guide] for a complete profile, missing-index diagnosis and a worked write budget. Use `tuner.queryAdvice(q)` to inspect a single filter. Call `profile:recommend()` on the instance for workload suggestions. No suggestion changes the database.

== Secondary index inspection

Use `require("persist.index")` on a trusted Standard owner.

#methods(
  [`index.list(db, collection)`], [Returns a detached array sorted by index name. Each entry contains `name`, `fields`, `compact` as a boolean, and `cover` as a field array when present. Available on all six stock providers.],
  [`index.check(db, target, budget, checkpoint)`], [Checks a regular secondary index. Set `target` to `{collection, name, storeId?}` using named keys. Pass `{rows, bytes}` as named budget keys. Start with a nil checkpoint and pass the returned opaque string to the next call until it is nil. Returns a report and the next checkpoint. Available on tree, mapped, SQLite and LMDB.],
)

The report contains `done`, per-step `rows` and `bytes`, and cumulative
`primaryRows`, `indexEntries`, `missing` and `wrongValue`. The final report
adds `ok` and `unexpected`. Unexpected entries include orphan and incorrect
keys. A key with an incorrect value contributes to `wrongValue`.
The check is read-only. Keep the database exclusively owned throughout.
See #link("index-rebuild.pdf")[Offline secondary index maintenance] for
checkpoint and repair guidance.

== Transactions, bulk writes, and recovery

#methods(
  [`db:transaction(fn)`], [Calls `fn(tx)` once. Access registered collections with `tx.name`. Returns the callback's first result after successful commit. Callbacks must finish without yielding. An uncaught error or failed staging rolls back the transaction.],
  [`c:insertMany(count, fill, opts)`], [Calls `fill(index, row)` with a cleared borrowed table. Set its `id` and fields. Returns the count and, for a job, its ID.],
  [`c:updateMany(query, update, opts)`], [Pass the collection or a supported query for that collection. Calls `update(row)` in primary-key order. Return a patch or `nil` to skip. Returns the number changed and, for a job, its ID.],
  [`c:updateMany(query, patch)`], [Apply a constant patch table to every match. Unchanged rows do not count.],
  [`c:deleteMany(query, opts)`], [Delete each matching destination row once. Returns the number deleted.],
  [`c:insertMany(source, map, opts)`], [Map each source row to a new record including an ID. A duplicate aborts the batch. Returns the number inserted.],
  [`c:updateMany(patch)`, `c:deleteMany()`, `c:insertMany(map):from(source)`], [Build a write. Add `where`, `whereNot`, `between`, `startsWith` or `requireBounded` and finish with `execute(opts)`. The patch may also be a function.],
  [`db:newJob()`], [Reserves and persists an opaque ID before starting a progressive bulk operation.],
  [`db:pending(limit, after)`], [Lists reserved and running jobs. The default limit is 32 and the maximum is 256. Continue using the last returned ID.],
  [`db:jobStatus(id)`], [Returns the persisted status or raises `PERSIST.JOB_MISSING` for an unknown ID.],
  [`db:abandon(id)`], [Marks a reserved or running job abandoned and returns its status. Committed rows remain.],
  [`db:attempt(fn)`], [Calls `fn(db)`. Returns `true, value` or `false, failure`. Handle commit uncertainty with the failure's `certainty` and `reconcile` fields.],
)

#note[*Check the destination before executing.* An unfiltered `c:deleteMany():execute()` deletes all its rows. To preview a filter, call `q:count()`. A separate preview does not freeze the set of matches.]

Atomic writes visit source rows in primary-key order. An update or delete must target its own collection. An insert needs a different source collection in the same database. A relationship may inspect staged changes in other collections but cannot probe the destination. Omit read ordering, projections, `take`, page tokens, `requireIndex` and statistics. A visit budget limits outer candidates. Exceeding it rolls back the batch. New write forms require a trusted Standard handle without a policy or provider key checks.

Bulk writes are atomic by default and join an enclosing transaction. Progressive jobs support numeric count-and-fill inserts and eligible scalar callback updates. Relationship writes, insert-from-query and bulk deletes are atomic only. On a supported durable Standard owner, pass `job = true` for an automatic ID or `job = id` for a reserved ID. Progressive jobs own their transaction boundaries and require an independent writer. Optional `chunkSize` sets the work per commit. Optional `onProgress(event)` runs after the commit. Optional `onError(event)` receives execution failures. Argument validation can fail before a callback is installed.

Retry a failed job with the same ID, operation, schema, input version, and deterministic callback. Source version labels can be supplied as `source`. Intervening writes can invalidate the job with `PERSIST.STALE`. Reconcile a failure with an unknown commit outcome before retrying. See #link("https://github.com/WinLua/lua-persist/blob/v0.8.0/docs/transactions04.typ")[Bulk transactions and recovery] for examples, provider limits, and callback rules.

== Subscriptions and reactions

#methods(
  [`q:subscribe(fn, opts)`], [Returns a subscription. Choose `mode = "diff"`, `"invalidate"`, or `"count"`. Set `initial = true` for initial delivery. `fn(event)` runs during dispatch after commit.],
  [`q:stream(fn, opts)`], [Returns a subscription whose body receives a `receive()` function. Yield through `receive()` to wait for the next event.],
  [`sub:pause()` / `sub:resume()`], [Suspends delivery or schedules a fresh comparison.],
  [`sub:statistics()` / `sub:close()`], [Gets available initial and refresh statistics, or stops delivery.],
  [`db:reaction(name, spec)`], [Registers a rule with `watch`, `writes`, and `run(event, tx)`. Durable rules require `version`. The returned handle can disable a volatile rule.],
  [`db:resumeReactions()`], [Restores durable queued work after reopening and registering matching declarations. Returns the number restored.],
  [`db:dispatch(limit)`], [Processes pending notifications and reactions and returns the number of work items processed. The default limit is 16.],
)

Ordinary observers may read during dispatch. Reactions may write to their declared destination collections through `tx`. Legacy reaction callbacks receive `event.items`. A durable rule with `stream = true` receives `event.count` and an iterator from `event:changes()` within the reaction callback. See the #link("https://github.com/WinLua/lua-persist/blob/v0.8.0/docs/developer.typ")[developer guide] for event fields and budgets.

== Owner operations and restricted profiles

#methods(
  [`c:preflight(row)`], [Native sizing check for a proposed row and its indexes. Returns sizes, `fits`, and a failure code when available.],
  [`db:capacity()` / `db:space()`], [Reports capacity or storage usage on supported providers.],
  [`db:compactStep(budget)`], [Runs one native idle maintenance step. The optional budget is 1–32. Returns true when the pass is complete.],
  [`db:cacheLimit(pages, purge)`], [Sets the cache ceiling on supported native owners. The build may impose a lower ceiling. A true purge flag clears the cache and supported native buffers.],
  [`db:cacheStats()`], [Returns native storage counters including `bytes`, `syncs`, `frameBytes`, `metadataBytes`, `spillBytes`, `bufferedSpills`, `bufferedReads` and `elidedSpills` where supported. See the developer guide for units.],
)

Restricted requests expose a smaller surface. See #link("https://github.com/WinLua/lua-persist/blob/v0.8.0/docs/private-mode.typ")[Private mode] for authorized projected reads, conditional writes, and retirement. See #link("https://github.com/WinLua/lua-persist/blob/v0.8.0/docs/sensitive-mode.typ")[Sensitive mode] for the native C session and wiping allocator. See #link("https://github.com/WinLua/lua-persist/blob/v0.8.0/docs/secret-mode.typ")[Secret mode] for authorized operations on opaque provider handles. The #link("https://github.com/WinLua/lua-persist/blob/v0.8.0/docs/security04.typ")[security matrix] records profile coverage and hardware qualification boundaries.

For legacy API compatibility, migration, and offline index maintenance, see the #link("https://github.com/WinLua/lua-persist/blob/v0.8.0/docs/developer.typ")[developer guide]. Native interfaces are declared in `native/tree.h`, `native/storage.h`, and `native/sensitive.h`. Methods with a leading underscore, object fields used for SDK state, and provider internals are implementation details.
