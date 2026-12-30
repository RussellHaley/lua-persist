# PQuery 0.8.0 manual

**Persist Query** (PQuery, or pq for short) is LuaPersist’s LINQ-style API. Follow a small inbox from opening the database to joining contacts, updating messages and counting unread conversations. The comparisons show how to move from 0.7 to LuaPersist 0.8.0. Use the fixture in section 1 for each example. Section 8 uses larger saved databases.

[Backend diagram](../../docs/figures/luapersist-1.svg) · [Covering reads](../../docs/figures/luapersist-2.svg) · [Atomic writes](../../docs/figures/luapersist-3.svg) · [LP Tuner](../../docs/tuner.typ)

## 1. Open the database and collections

If the database already exists, open it with its original provider and layout. Use `db:collection(name)` to load each stored schema. This example opens a classic file store.

```lua
local persist = require("persist")
local db = persist.open("mail.db", {provider = "file"})
local contacts = db:collection("contacts")
local accounts = db:collection("accounts")
local messages = db:collection("messages")
local calls = db:collection("calls")
local welcomeMessages = db:collection("welcomeMessages")

-- Run the queries in this manual, then call db:close().
```

For a disposable example, use the following setup instead. It runs on LuaPersist 0.7.0. After either setup, each example defines the queries, callbacks, and values it needs. Expected results use the original fixture.

```lua
local persist = require("persist")
local db = persist.open()

local contacts = db:create("contacts", {indexes = {"city"}})
local accounts = db:create("accounts")
local messages = db:create("messages", {
    indexes = {
        "timestamp", "contactId", "status",
        {name = "contactUnread", fields = {"contactId", "unread"}},
    },
})
local calls = db:create("calls", {indexes = {"timestamp"}})
local welcomeMessages = db:create("welcomeMessages")

db:transaction(function()
    contacts:insert({id = 42, name = "Ada", city = "Calgary"})
    contacts:insert({id = 43, name = "Noor", city = "Calgary"})
    contacts:insert({id = 44, name = "Lin", city = "Edmonton"})
    contacts:insert({id = 45, name = "Emi", city = "Calgary"})
    contacts:insert({id = 46, name = "Jo", city = "Calgary"})

    accounts:insert({id = 1, enabled = true})
    accounts:insert({id = 2, enabled = false})

    calls:insert({id = 201, contactId = 42, timestamp = 95})
    calls:insert({id = 202, contactId = 45, timestamp = 45})

    local function message(id, contactId, accountId, timestamp, unread, status, body)
        messages:insert({
            id = id, contactId = contactId, accountId = accountId,
            timestamp = timestamp, unread = unread, status = status,
            body = body, bytes = #body, priority = "normal",
        })
    end

    message(101, 42, 1, 100, true,  "inbox",    "On my way")
    message(102, 43, 1, 100, true,  "inbox",    "Meet at noon")
    message(103, 42, 1,  90, false, "inbox",    "Thanks")
    message(104, 44, 1,  80, true,  "inbox",    "Hello")
    message(105, 99, 1,  70, true,  "inbox",    "Unknown sender")
    message(106, 42, 2,  60, false, "archived", "Old copy")
    message(107, 45, 1,  50, false, "inbox",    "See you")
    message(108, 42, 1,  40, true,  "inbox",    "One more thing")
end)
```

The timestamp index supplies newest-first traversal. The contact index supports finding messages for one contact, and the compound `contactUnread` index lets an existence check probe one contact and one unread value together. Message 105 deliberately references a missing contact. Contact 46 has no messages.

## 2. Build a query with where and whereNot

`where("unread", true)` adds an equality filter. `where(fn)` accepts a Lua predicate. Both forms are available today. A chain describes the query until a terminal such as `first()`, `any()`, `count()`, `each(fn)`, or `toTable()` evaluates it.

The 0.8 relationship overload extends the same methods. The related collection or query supplies the rows to match.

| Form | Meaning | Status |
| --- | --- | --- |
| `where(field, value)` | Keep rows whose field equals the value. | In 0.7 |
| `where(fn)` | Keep rows for which the callback returns a truthy value. | In 0.7 |
| `whereNot(field, value)` | Keep rows whose field differs from the value. | New in 0.8 |
| `whereNot(fn)` | Keep rows for which the callback returns a falsy value. | New in 0.8 |
| `where(localField, relatedQuery, relatedField)` | Keep rows with at least one qualifying match in the related query. | New in 0.8 |
| `whereNot(localField, relatedQuery, relatedField)` | Keep rows with zero qualifying matches in the related query. | New in 0.8 |

For the last two forms, `relatedField` defaults to `id`, and a collection is a valid related query. Each call adds a condition to the chain. Relationship filters return each qualifying outer row once, even if several related rows match. In 0.8, the related query supplies declarative field equalities and uses the same database handle. The executor uses a primary lookup or an indexed equality probe. A reverse lookup whose constrained fields do not cover a complete index prefix raises `PERSIST.NO_INDEX`.

### Filter across three collections

Find the latest unread messages from Calgary contacts on enabled accounts. The 0.7 example collects matching IDs ahead of the message query. The 0.8 query gives the planner both relationships, so it can look up each candidate’s contact and account in the active reader.

#### LuaPersist 0.7 · Build lookup tables

```lua
local calgary, enabled = {}, {}
contacts:where("city", "Calgary"):each(function(contact)
    calgary[contact.id] = true
end)
accounts:where("enabled", true):each(function(account)
    enabled[account.id] = true
end)

local latest = messages
    :where("unread", true)
    :where(function(message)
        return calgary[message.contactId]
            and enabled[message.accountId]
    end)
    :orderByDescending("timestamp")
    :thenByDescending("id")
    :take(20):toTable()
-- IDs in order: 102, 101, 108
```

#### PQuery 0.8 · Declare both relationships

```lua
local calgary = contacts:where("city", "Calgary")
local enabled = accounts:where("enabled", true)

local eligible = messages
    :where("unread", true)
    :where("contactId", calgary)       -- matches contacts.id
    :where("accountId", enabled)      -- matches accounts.id

local latest = eligible
    :orderByDescending("timestamp")
    :thenByDescending("id")
    :take(20)
    :toTable()

for _, message in ipairs(latest) do
    print(message.id, message.body)
end
-- IDs in order: 102, 101, 108
```

`take(20)` counts matching messages. The descending ID breaks timestamp ties. Save the filter before adding presentation options if you also want to use it in a bulk write.

### Ask which records have no match

Find contacts who have at least one message and zero unread messages.

#### LuaPersist 0.7 · Track who has messages

```lua
local hasMessage, hasUnread = {}, {}
messages:each(function(message)
    hasMessage[message.contactId] = true
    if message.unread then
        hasUnread[message.contactId] = true
    end
end)

local caughtUp = contacts:where(function(contact)
    return hasMessage[contact.id] and not hasUnread[contact.id]
end):select("id"):toTable()
-- {45}
```

#### PQuery 0.8 · Ask for a match and an absence

```lua
local unread = messages:where("unread", true)

local caughtUp = contacts
    :where("id", messages, "contactId")
    :whereNot("id", unread, "contactId")
    :select("id")
    :toTable()
-- {45}
```

With just the `whereNot` clause, the result would include contact 46, who has no messages. This is the SQL `NOT EXISTS` pattern. The related predicate determines what counts as a match. The planner checks the `contactUnread` index for one contact at a time and stops on the first match.

For the inverse check, see [Audit dangling contact references](#audit-dangling-contact-references) in the appendix.

PQuery uses LuaPersist’s typed key equality. The integer `42` and string `"42"` are distinct. A missing local field yields no relationship match, so it passes `whereNot`. An invalid key type raises a validation error. For scalar `whereNot(field, value)`, a missing field differs from a supplied scalar value. A read failure or an access failure must propagate. The executor must establish absence before returning a row.

## 3. Return fields from both sides

Relationship filters are handy when the result is still a message or contact. Use a projecting join when the result needs fields from more than one collection. A joined projection receives the records as separate Lua arguments.

| Form | Output |
| --- | --- |
| `q:join(rightQuery, localField, relatedField)` | One result for every matching pair. |
| `q:leftJoin(rightQuery, localField, relatedField)` | All matching pairs plus one result for each unmatched left row, with `nil` in the right argument. |
| `q:crossJoin(rightQuery)` | Every pair from the two inputs. Moses calls the array version of this operation `xprod`. |

The right field defaults to `id`. A different right field needs a single-field index. Put sort order and ranges on the left query. Keyed right inputs can filter rows, but must omit ordering, ranges, limits and projection. The join preserves left traversal order. Each matching right group follows its index order. `take` after the join limits output pairs. Without `select` you receive a packed tuple with `.n`, even when a left join produces a missing partner. See [Three collections in one result](#three-collections-in-one-result).

### Inner join

Return each message alongside its Calgary contact’s name. The 0.7 version builds a lookup table for those names. The join handles the lookup and hands both records to the projection.

#### LuaPersist 0.7 · Look up names in Lua

```lua
local names = {}
contacts:where("city", "Calgary"):each(function(contact)
    names[contact.id] = contact.name
end)

local namedMessages = messages
    :where(function(message)
        return names[message.contactId] ~= nil
    end)
    :select(function(message)
        return {
            id = message.id, body = message.body,
            contact = names[message.contactId],
        }
    end)
    :take(20):toTable()
```

#### PQuery 0.8 · Join and project

```lua
local namedMessages = messages
    :join(contacts:where("city", "Calgary"), "contactId")
    :select(function(message, contact)
        return {id = message.id, body = message.body, contact = contact.name}
    end)
    :take(20)
    :toTable()
```

### Left join

Keep messages whose contact is missing. The example labels message 105 as an unknown contact.

#### LuaPersist 0.7 · Keep every message in the loop

```lua
local history = {}
for _, message in ipairs(messages:toTable()) do
    local contact = contacts:get(message.contactId)
    history[#history + 1] = {
        id = message.id, body = message.body,
        contact = contact and contact.name or "Unknown contact",
    }
end
```

#### PQuery 0.8 · Keep unmatched rows with leftJoin

```lua
local history = messages
    :leftJoin(contacts, "contactId")
    :select(function(message, contact)
        return {
            id = message.id,
            body = message.body,
            contact = contact and contact.name or "Unknown contact",
        }
    end)
    :toTable()
```

In the loop, the message read and each contact lookup are separate reads. The join reads both collections in one transaction. A filter on the right input can also make a row unmatched. For example, left-joining only Calgary contacts would yield `nil` for an Edmonton contact.

### Cross join

Show up to 20 pairs of Calgary contacts and enabled accounts.

#### LuaPersist 0.7 · Pair rows in nested loops

```lua
local calgary = contacts:where("city", "Calgary"):toTable()
local enabled = accounts:where("enabled", true):toTable()
local assignments = {}

for _, contact in ipairs(calgary) do
    if #assignments == 20 then break end
    for _, account in ipairs(enabled) do
        if #assignments == 20 then break end
        assignments[#assignments + 1] = {
            contactId = contact.id, accountId = account.id,
        }
    end
end
-- Four pairs on the example data.
```

#### PQuery 0.8 · Pair rows with crossJoin

```lua
local assignments = contacts:where("city", "Calgary")
    :crossJoin(accounts:where("enabled", true))
    :select(function(contact, account)
        return {contactId = contact.id, accountId = account.id}
    end)
    :take(20)
    :toTable()
-- Four pairs on the example data.
```

The executor can emit pairs incrementally. With 100 contacts and 50 accounts, there are still 5,000 possible pairs. A result limit controls output size. A separate visit budget controls the work of finding results.

## 4. Bulk writes in two styles

Use **query-first** when you already have a filter, or **write-first** when you want to read the operation from top to bottom. They use the same bulk writer and filter semantics. In the write-first form, `execute()` is the terminal. In the query-first form, the call itself is the terminal.

Each comparison uses the original fixture, and the return value counts rows inserted, updated, or deleted. The update example shows all three forms together. The appendix includes the alternate query-first forms for delete and insert.

### Update destination rows

All three forms give the same three unread messages high priority. In 0.7 the callback decides eligibility and returns the patch. In the query-first form, `eligible` is a query you can also preview. The write-first form keeps the patch and filters together.

#### LuaPersist 0.7 · Plain Lua callback

```lua
local function eligible(message)
    if message.unread ~= true
        or message.contactId == nil
        or message.accountId == nil
    then
        return nil
    end

    local contact =
        contacts:get(message.contactId)
    if not contact
        or contact.city ~= "Calgary"
    then
        return nil
    end

    local account =
        accounts:get(message.accountId)
    if account
        and account.enabled == true
    then
        return {priority = "high"}
    end
end

local changed = messages:updateMany(
    messages, eligible
)
-- 3
```

#### PQuery 0.8 · Query-first update

```lua
local eligible = messages
    :where("unread", true)
    :where("contactId",
        contacts:where("city", "Calgary"))
    :where("accountId",
        accounts:where("enabled", true))

local changed = messages:updateMany(
    eligible,
    function()
        return {priority = "high"}
    end
)
-- 3
```

#### PQuery 0.8 · Write-first update

```lua
local changed = messages
    :updateMany({priority = "high"})
    :where("unread", true)
    :where("contactId",
        contacts:where("city", "Calgary"))
    :where("accountId",
        accounts:where("enabled", true))
    :execute()
-- 3
```

A write-first update can also take a patch function. Existing update callbacks receive a detached destination row and can return `nil` to skip it. A reusable query answers *which rows to change*. The patch answers *what to write*.

### Delete destination rows

Only message 106 matches. The 0.7 example collects a bounded list of archived candidates and loops over the individual deletes inside a transaction. The builder keeps the criteria attached to the delete.

#### LuaPersist 0.7 · Delete in a transaction loop

```lua
local deleted = db:transaction(function()
    local archived = messages:where("status", "archived")
        :requireIndex():requireBounded(32):toTable()
    local count = 0

    for _, message in ipairs(archived) do
        local contact = contacts:get(message.contactId)
        local account = accounts:get(message.accountId)
        if contact and contact.city == "Calgary"
            and account and account.enabled == false then
            messages:delete(message.id)
            count = count + 1
        end
    end
    return count
end)
-- 1
```

#### PQuery 0.8 · Write-first delete

```lua
local deleted = messages:deleteMany()
    :where("status", "archived")
    :where("contactId", contacts:where("city", "Calgary"))
    :where("accountId", accounts:where("enabled", false))
    :execute()
-- 1
```

Both delete from `messages`. The contact and account supply criteria. An absence filter can be used here as well. For a saved filter, see [Query-first delete](#query-first-delete) in the appendix.

### Insert destination rows from a query

`from` identifies the source rows. Here, the contact ID is also the welcome message ID, giving one intended welcome record per contact. The 0.7 count-and-fill API takes a count and a position. The 0.8 API passes the source contact directly to the mapping function.

#### LuaPersist 0.7 · Collect contacts, then fill rows

```lua
local calgary = contacts:where("city", "Calgary"):toTable()

local inserted = welcomeMessages:insertMany(#calgary, function(i, row)
    local contact = calgary[i]
    row.id = contact.id
    row.contactId = contact.id
    row.body = "Welcome, " .. contact.name .. "!"
end)
-- 4
```

#### PQuery 0.8 · Write-first insert

```lua
local inserted = welcomeMessages:insertMany(function(contact)
    return {
        id = contact.id,
        contactId = contact.id,
        body = "Welcome, " .. contact.name .. "!",
    }
end)
    :from(contacts:where("city", "Calgary"))
    :execute()
-- 4
```

A duplicate ID raises an error and rolls back the atomic write. Give `from` a different collection from the same database. The source and its relationship probes cannot depend on the destination. See [Query-first insert](#query-first-insert) for the saved-query form.

### Transactions and compatibility

- Relationship filters for an atomic write read through the active writer. They can see changes already staged in that transaction. A preview from an earlier read is a separate evaluation.
- Updates and deletes visit the destination in primary-key order. Use equality, callback, relationship, range or prefix predicates. Omit ordering, projections, paging and `take`. The builder also accepts `requireBounded(n)` to cap examined source rows. Exceeding the budget aborts the write. A projecting join can repeat rows and cannot be used as a write source.
- Existing `insert(row)`, `delete(id)`, `insertMany(count, fill, opts)`, and `updateMany(query, patchFn, opts)` are 0.7 entry points. The numeric first argument still selects the count-and-fill insert. A query plus a callback selects the insert-from-query form.
- Use `execute()` on a builder. Omitting a filter selects the whole collection. Callbacks that produce inserted rows must return a row. Callbacks that patch rows can return `nil` to skip. The new forms are atomic. Keep existing progressive jobs on their supported 0.7 forms.

## 5. Use Moses-style collection operations

Moses gives Lua a familiar vocabulary for grouping, reducing, and combining collections. PQuery already has the `filter` and `map` aliases. These extensions give similar operations a chance to use storage order and indexes. [Moses API reference](https://yonaba.github.io/Moses/doc/)

### Count unread messages per contact

Both forms return a table keyed by contact ID. The `countBy` lets the executor handle grouping. See [Streaming grouped counts](#streaming-grouped-counts) in the appendix when the caller can consume one count at a time.

#### LuaPersist 0.7 · Count in a visitor

```lua
local unreadByContact = {}
messages:where("unread", true):each(function(message)
    local id = message.contactId
    unreadByContact[id] = (unreadByContact[id] or 0) + 1
end)
print(unreadByContact[42] or 0)  -- 2
```

#### PQuery 0.8 · Count by a field

```lua
local unreadByContact = messages:where("unread", true):countBy("contactId")
print(unreadByContact[42] or 0)  -- 2
```

Both examples group by the value on the message, so the missing contact ID 99 can still have a count. Use a contact existence filter to restrict the result to known contacts.

### Aggregate, deduplicate, and combine

| Operation | Result and cost |
| --- | --- |
| `sum("bytes")`, `min("timestamp")`, `max("timestamp")` | Return a scalar aggregate. The executor can scan with one accumulator. |
| `all(fn)` | Return whether every selected row satisfies the predicate. Can stop at the first failure. An empty input succeeds. |
| `reduce(initial, fn)` | Return an accumulator built by a Lua callback. The callback controls its shape and memory use. |
| `distinct("contactId")` | Produce a query of unique scalar values. A compatible index makes equal values adjacent. |
| `union(other)`, `intersect(other)`, `except(other)` | Combine compatible scalar queries by value, with duplicate-free results. A shared index order allows a streaming merge. |
| `groupBy("contactId")` | Materialize rows keyed by group. Memory grows with the rows returned. |

```lua
local unreadBytes = messages:where("unread", true):sum("bytes")
local uniqueSenders = messages:distinct("contactId"):toTable()
```

### Find which contacts still need a call

Find known contacts with messages in a time window and remove those already called in that window. The Lua example uses a table keyed by contact ID. The set query says which values to subtract and lets the planner choose how to combine them.

#### LuaPersist 0.7 · Subtract from an ID table

```lua
local windowStart, windowEnd = 50, 100
local known, pending = {}, {}

contacts:each(function(contact) known[contact.id] = true end)
messages:between("timestamp", windowStart, windowEnd)
    :each(function(message)
        if known[message.contactId] then
            pending[message.contactId] = true
        end
    end)
calls:between("timestamp", windowStart, windowEnd)
    :each(function(call)
        pending[call.contactId] = nil
    end)

local stillToCall = {}
for id in pairs(pending) do
    stillToCall[#stillToCall + 1] = id
end
table.sort(stillToCall)
-- Contact IDs: 43, 44, 45
```

#### PQuery 0.8 · Subtract with except

```lua
local windowStart, windowEnd = 50, 100

local messaged = messages
    :between("timestamp", windowStart, windowEnd)
    :where("contactId", contacts)
    :distinct("contactId")

local called = calls
    :between("timestamp", windowStart, windowEnd)
    :distinct("contactId")

local stillToCall = messaged:except(called):toTable()
-- Contact IDs: 43, 44, 45
```

A time index can produce IDs out of order. The set executor keeps distinct keys and sorts them when it cannot stream an ordered input. Use `:explain().streaming` to check your plan. Output is unique and ascending. Finite numbers, byte strings and booleans are supported. Missing keys raise an error. `sum` returns zero on empty input and checks overflow. `min` and `max` return `nil` on empty input and require one type. A reducer receives the accumulator, value and position or ID. Return the next non-nil accumulator.

## 6. Keep phone requests small

**Choose the operation by what the screen needs.** Use `where` to test a relationship, `join` to return fields from both rows, and `eachCountBy` to consume one count at a time. Only collect a table when the result fits in memory. The join and aggregate modules load on first use.

### Open one reader per request

A single joined read shares a snapshot. For inbox paging, keep contact matching inside the message query so a related lookup sees the same revision as the message. The executor can reuse a bounded number of typed lookup decisions within a read.

For reverse existence, index `messages(contactId, unread)` so that looking for unread messages from one contact is a prefix probe. For a projecting join on `contactId`, declare the single-field index too. A one-to-many join must enumerate individual matches. Pair a result limit with `requireBounded` to cap candidate visits.

### Resume even when a page finds nothing

Both examples load one UI page. In 0.7, page messages first, collect contact IDs, then batch-fetch contacts between reads. In 0.8, one terminal keeps looking for matches until it hits the result or work limit.

#### LuaPersist 0.7 · Page messages and fetch contacts

```lua
local byTime = messages:orderByDescending("timestamp")
    :thenByDescending("id")

local function loadPage(token)
    local query = token and byTime:after(token) or byTime
    local source = query:page(20)
    local ids, slots = {}, {}

    for _, message in ipairs(source.rows) do
        local id = message.contactId
        if message.unread and id and not slots[id] then
            ids[#ids + 1] = id
            slots[id] = #ids
        end
    end

    local fetched = contacts:getMany(ids)
    local rows = {}
    for _, message in ipairs(source.rows) do
        local slot = slots[message.contactId]
        local contact = slot and fetched[slot].value
        if message.unread and contact and contact.city == "Calgary" then
            rows[#rows + 1] = message
        end
    end
    return {rows = rows, next = source.next}
end

local page = loadPage()
-- Pass page.next on the next UI request when it is present.
```

#### PQuery 0.8 · Page matches with a work budget

```lua
local inbox = messages
    :where("unread", true)
    :where("contactId", contacts:where("city", "Calgary"))
    :orderByDescending("timestamp")
    :thenByDescending("id")
    :withStats()

local function loadPage(token)
    local query = token and inbox:after(token) or inbox
    return query:page(20, {maxCandidates = 256})
end

local page = loadPage()
for _, message in ipairs(page.rows) do
    print(message.id, message.body)
end
local nextToken = page.next
-- Pass nextToken to loadPage on the next UI request, when it is present.
```

`maxCandidates` caps outer rows examined per page. Each qualifying plan also has a bounded number of related probes per outer row. These are logical limits. Physical I/O, row decode cost, result bytes, and Lua memory still need measurement. The `20` and `256` values are examples.

Use `inbox:explain()` to inspect the outer index and related lookup strategy without fetching rows. With `withStats()`, a page can report outer visits, returned rows, related storage probes, and cache hits. Count a failed lookup as a probe. Those counters explain why an empty page can still represent useful work.

If the work budget is reached, a page can contain fewer matches or zero matches. Its opaque `next` token advances past the last fully evaluated outer row. A continuation can be present before the executor knows whether any more matches exist. When the executor proves the scan is finished, it returns no next token. A revision change invalidates the token and the caller starts again from the first page.

Each page uses a fresh reader. Keep the token with its original query and database handle. Use `page` for resumable relationship filters. A projecting join or scalar set has no continuation token. Its visit budget raises an error on exhaustion.

### Qualify it on the handset

Start with trusted Standard handles. Restricted profiles need admission for both collections and a rule for what may be revealed by an existence or absence result. Reject unsupported combinations before visiting rows. Keep contact keys, values, and authorization details out of diagnostics.

Compare indexed PQuery against the paged Lua `getMany` approach and matched SQLite+C on an encrypted synthetic 100,000-message workload. Vary match frequency, contact reuse, orphan references, and duplicate timestamps. Measure outer visits, related probes, cache hits, physical reads, peak Lua and native RAM, first-page latency, and tail latency. Test empty pages that still advance, token invalidation, early cancellation, and recovery from a failed read. Run a provider correctness matrix and measure the encrypted phone path on the intended device before enabling it there.

## 7. Verify LuaPersist 0.8.0

Run from the 0.8.0 source directory. Point `PQUERY_BUNDLE` at the extracted performance bundle containing `datasets`, `sdk` and `native`. The manual runner gives each mutation a fresh fixture, checks its result and fails on an unreviewed change to the example count.

```sh
make conformance
make benchmark-pquery-manual PQUERY_BUNDLE=/path/to/pquery-suite
make verify
```

- **API checks.** Open `build/conformance/index.html` to find tests by function. Each hit means a test entered a method directly or through another method. The instrumented copy is temporary. `make verify` uses the original sources for the broader host checks.
- **Same data, two ways.** The model test repeats a seeded series of inserts, edits, deletes, rollbacks and bulk writes. It compares the stored rows, grouped counts, sums, missing relationships, three-way projections and set difference with ordinary Lua.
- **Scope.** Use one Standard handle for these examples. Projecting joins and collection operations read committed data. New relationship writes can read earlier changes in the active transaction. Protected handles, live joined results, resumable join pages and progressive multi-collection writes are outside these examples.
- **Device release.** Host tests check results and planner contracts. Measure stack, peak RAM, latency and write traffic on the target phone before setting production limits. `groupBy` stores rows, `countBy` stores counts, and a non-streaming set plan retains unique keys.

## 8. Run examples against a saved dataset

The performance bundle includes three populated databases and their input TSVs. These examples use the 0.8 SDK and the included native LPS3 provider. Run from the extracted bundle directory with the 0.8 `LUA_PATH` and your crypto provider’s `LUA_CPATH`. Run the examples inside a writable copy of the bundle. The runner copies each database and fixture key before timing. The examples need the key to have mode `0600`.

```lua
local persist = require("persist")
local db = persist.open("datasets/skewed/snapshot.db", {
    provider = "tree", layout = "binary", compression = "lz4",
    encryption = {keyFile = "datasets/synthetic.key"}, cachePages = 32,
})
local contacts = db:collection("contacts")
local accounts = db:collection("accounts")
local messages = db:collection("messages")
```

On the original macOS host, run examples from a Lua file in the extracted bundle with these paths. Use `sdk/0.7` in both Lua paths for examples labeled 0.7.

```sh
chmod 600 datasets/synthetic.key
LUA_PATH='./sdk/0.8/?.lua;./sdk/0.8/?/init.lua;;' \
LUA_CPATH='./native/mbedtls/?.so;;' lua example.lua
```

### Find the newest unread messages across three collections

The 0.7 query uses one lookup table for each related collection. Both versions sort newest first and use the message ID to break timestamp ties. For the plain Lua version, iterate the ordered collection with `each`, test all three conditions inside the loop, and return false once you have 20 rows.

#### LuaPersist 0.7 · Build lookup tables and filter

```lua
local inCity, enabled = {}, {}
contacts:where("city", "Common"):select("id"):each(function(id)
    inCity[id] = true
end)
accounts:where("enabled", true):select("id"):each(function(id)
    enabled[id] = true
end)
local latest = messages:orderByDescending("timestamp")
    :where("unread", true)
    :where(function(row)
        return inCity[row.contactId] and enabled[row.accountId]
    end)
    :take(20):toTable()
```

#### PQuery 0.8 · Keep both relationships in the query

```lua
local eligible = messages:where("unread", true)
    :where("contactId", contacts:where("city", "Common"))
    :where("accountId", accounts:where("enabled", true))

local latest = eligible:orderByDescending("timestamp"):take(20):toArray()
local newest = eligible:orderByDescending("timestamp"):first()
local total = eligible:count()
assert(#latest == 0 or latest[1].id == newest.id)
assert(total >= #latest)
```

### Find contacts with messages and nothing unread

The two relationships answer different questions. The first needs one hit in the `contactId` index. The second uses the `contactUnread` compound index to check for an unread message. Multiple messages for a contact still produce one contact ID.

#### LuaPersist 0.7 · Build two sets in one pass

```lua
local seen, unread = {}, {}
messages:each(function(row)
    seen[row.contactId] = true
    if row.unread then unread[row.contactId] = true end
end)
local caughtUp = contacts:where(function(contact)
    return seen[contact.id] and not unread[contact.id]
end):select("id"):toTable()
```

#### PQuery 0.8 · Probe two indexes

```lua
local caughtUp = contacts:where("id", messages, "contactId")
    :whereNot("id", messages:where("unread", true), "contactId")
    :select("id")

local plan = caughtUp:explain()
assert(plan.related[1].index == "contactId")
assert(plan.related[2].index == "contactUnread")
local ids, stats = caughtUp:withStats():toArray()
print(#ids, stats.relatedProbes, stats.relatedCacheHits)
```

### Traverse a sparse inbox through empty pages

This version walks the entire inbox. Change `"Rare"` to `"Absent"` to exercise a complete scan with zero matches. The first-screen benchmark adds a cap of 256 total candidates and stops as soon as it has 20 matches.

```lua
local inbox = messages:orderByDescending("timestamp")
    :where("unread", true)
    :where("contactId", contacts:where("city", "Rare"))
    :select("id"):withStats()

local token, matches, emptyPages = nil, 0, 0
repeat
    local request = token and inbox:after(token) or inbox
    local page = request:page(40, {maxCandidates = 128})
    assert(page.stats.visited <= 128)
    matches = matches + #page.rows
    if #page.rows == 0 and page.next then emptyPages = emptyPages + 1 end
    token = page.next
until not token

print(matches, emptyPages)
db:close()
```

### Historical host performance

These archived warm medians in milliseconds describe the earlier relationship-filter implementation on Mbed TLS. They predate projecting joins, the new writes and collection operations. The fastest median in each row is bold. The current correctness checks are described in section 7.

| Dataset and query | PQuery 0.8 | LP 0.7 query API | Plain Lua through LP 0.7 |
| --- | ---: | ---: | ---: |
| mixed · Common first screen | 0.440 | **0.415** | 0.484 |
| skewed · Rare first screen | 0.766 | **0.743** | 0.758 |
| high-cardinality · Empty first screen | 1.359 | **1.260** | 1.357 |
| skewed · Rare full scan | 331.844 | **316.605** | 323.697 |
| mixed · First match across three collections | **0.047** | 0.474 | 0.839 |
| high-cardinality · Count across three collections | 481.261 | **209.043** | 260.597 |
| skewed · Contacts with no unread messages | **8.412** | 199.878 | 203.090 |
| high-cardinality · Same absence query with 30,000 contacts | **94.194** | 216.178 | 216.071 |

The first-match terminals can stop as soon as a row qualifies. A count or a full scan visits every candidate in its plan, so many distinct contacts can make per-row probes costlier than building a lookup table once. For reverse absence, compare the number of contacts probed with the number of messages the Lua baselines scan.

The timings are warm host measurements on a reopened copy of an encrypted snapshot. All arms use the same native module within each crypto comparison. The LuaPersist 0.7 arms use the tagged 0.7 Lua SDK. These runs leave handset latency, physical reads, and peak RAM unmeasured.

See the [four-suite guide](README.md) for fixture layout, replay commands and raw result files. The historical benchmark bundle is distributed separately.

## Appendix. Additional syntax examples

### Query-first delete

Use this form when you already have the criteria as a query. It deletes the same message as the write-first example in section 4.

```lua
local archived = messages
    :where("status", "archived")
    :where("contactId", contacts:where("city", "Calgary"))
    :where("accountId", accounts:where("enabled", false))

local deleted = messages:deleteMany(archived)
-- 1
```

### Query-first insert

Pass a saved source query and a function that creates a destination record. This inserts the same four rows as the write-first example in section 4.

```lua
local calgary = contacts:where("city", "Calgary")

local function welcome(contact)
    return {
        id = contact.id,
        contactId = contact.id,
        body = "Welcome, " .. contact.name .. "!",
    }
end

local inserted = welcomeMessages:insertMany(calgary, welcome)
-- 4
```

### Streaming grouped counts

Use `eachCountBy` when the caller can process counts in order. With a matching index, equal contact IDs arrive together and the executor can emit a group when the key changes.

```lua
messages:where("unread", true)
    :eachCountBy("contactId", function(contactId, count)
        print(contactId, count)
    end)
```

### Audit dangling contact references

An absence test also finds references to missing contacts. The Lua predicate limits the audit to messages that have a contact ID.

```lua
local dangling = messages
    :where(function(message) return message.contactId ~= nil end)
    :whereNot("contactId", contacts)
    :select("id")
    :toTable()
-- {105}
```

### Plain Lua · First screen through LuaPersist 0.7

Open the benchmark collections as in section 8 with the tagged 0.7 SDK. This is the point-read baseline for the first-screen workload. The code does at most two requests for 128 outer rows. It caches both hits and misses within each page. If you need a complete traversal, remove the two-request limit, collect every match, and continue until the token disappears.

```lua
local ordered = messages:orderByDescending("timestamp")
local latest, token = {}, nil
for _ = 1, 2 do
    local query = token and ordered:after(token) or ordered
    local page = query:page(128)
    local cached = {}
    for _, row in ipairs(page.rows) do
        if row.unread then
            local contact = cached[row.contactId]
            if contact == nil then
                contact = contacts:get(row.contactId) or false
                cached[row.contactId] = contact
            end
            if contact and contact.city == "Rare" then
                latest[#latest + 1] = row.id
                if #latest == 20 then break end
            end
        end
    end
    token = page.next
    if #latest == 20 or not token then break end
end
```

### Plain Lua · Reverse absence through LuaPersist 0.7

Mark each contact as caught up when you encounter its first read message. Any unread message replaces that decision with false. Then walk the contacts in ID order. Contact IDs with no messages never enter the result.

```lua
local caughtUp = {}
messages:each(function(row)
    if row.unread then
        caughtUp[row.contactId] = false
    elseif caughtUp[row.contactId] == nil then
        caughtUp[row.contactId] = true
    end
end)

local ids = {}
contacts:each(function(contact)
    if caughtUp[contact.id] then ids[#ids + 1] = contact.id end
end)
```

### Three collections in one result

For each unread message, return its sender’s name and the enabled account ID. Chained keyed joins read each local key from the first row. The selector receives the rows in chain order. The missing sender on message 105 drops out of this inner join.

```lua
local inbox = messages:where("unread", true)
    :orderByDescending("timestamp"):thenByDescending("id")
    :join(contacts, "contactId")
    :join(accounts:where("enabled", true), "accountId")
    :select(function(message, sender, account)
        return {id = message.id, from = sender.name, account = account.id}
    end)
    :requireBounded(64):take(20):toTable()
-- 102 Noor, 101 Ada, 104 Lin, 108 Ada
```

### Group rows or reduce them

Use `groupBy` when you need whole messages. Use `reduce` for a custom calculation that keeps only a running value. These calls are independent terminals on the same reusable query.

```lua
local unread = messages:where("unread", true)
local groups = unread:groupBy("contactId")
local firstTime = unread:min("timestamp")
local lastTime = unread:max("timestamp")
local allHaveText = unread:all(function(m) return m.bytes > 0 end)
local total = unread:reduce(0, function(bytes, m)
    return bytes + m.bytes
end)
-- Two unread messages for contact 42, times 40 through 100, 54 bytes
```

### Compare message and call history

A union lists anyone seen in either history. An intersection finds IDs seen in both. A difference keeps only the IDs on the left. Contact 99 is still present in message history even though there is no corresponding contact.

```lua
local senders = messages:distinct("contactId")
local callers = calls:distinct("contactId")
local either = senders:union(callers):toTable()  -- 42, 43, 44, 45, 99
local both = senders:intersect(callers):toTable() -- 42, 45
local onlyMessages = senders:except(callers):toTable() -- 43, 44, 99
```

### Flag messages with a missing contact

A missing sender does not require a preliminary Lua loop. Use an absence filter on the update itself. Only message 105 changes.

```lua
local changed = messages:updateMany({priority = "review"})
    :whereNot("contactId", contacts)
    :requireBounded(16)
    :execute()
-- 1
```
