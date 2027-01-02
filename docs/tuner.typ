#import "style.typ": *
#show: template.with("LP Tuner", version: "0.8.0")
= Which index would help this workload?

*LP Tuner* is the optional LuaPersist workload profiler. It watches queries on a trusted Standard handle, records committed writes and suggests indexes for testing. The application decides when to collect data. The tuner keeps its counters in memory and leaves the catalog alone.

#image("figures/luapersist-4.svg",width:100%)

== Two starting points

- *One slow filter.* Call `require("persist.tuner").queryAdvice(q)` on an idle database. Inspect the current index and alternatives you already have. The query must use unordered, declarative equality conditions on distinct fields.
- *A whole workload.* Create a profile with `new`, attach it at open, then call `snapshot` and `recommend` outside transactions. Include the writes that would pay for a new index.

#pagebreak()
= Try it in memory

Run this script with the full 0.8.0 Lua package. Only the second half uses illustrative replay totals. The first half collects real counters from the five rows it inserts.

```lua
local persist = require("persist")
local tuner = require("persist.tuner")
local profile = tuner.new{maxShapes=16, maxCollections=4, minExecutions=3}
local db = persist.open(nil, {tuner=profile})
local messages = db:create("messages")

db:transaction(function()
    for i=1,5 do
        messages:insert{id=i, unread=i<=2}
    end
end)

local q = messages:where("unread", true)
for i=1,3 do
    assert(#q:toArray() == 2)
end

local report = profile:snapshot()
local c = assert(profile:recommend()[1])
print(c.collection, c.definition.field, c.status)
print(c.executions, c.visited, c.discarded, c.committedRows)
assert(c.visited == 15 and c.discarded == 9)
assert(report.droppedQueries == 0 and report.unattributedRows == 0)

-- Illustrative totals only. Replace them with paired measurements.
local function score(cap)
    local ranked = profile:recommend{
        policy={maxExtraBytes=cap, readNsPerExtraByte=2},
        replay={{
            collection=c.collection, definition=c.definition,
            reads={{calls=100, samples=10, beforeNs=5000, afterNs=2000}},
            writes={{calls=20, samples=5, beforeBytes=4096, afterBytes=5120}}
        }}
    }
    return ranked[1]
end

local choice = score(8192)
assert(choice.status == "recommend" and choice.score == 21808)
assert(score(2048).status == "over write budget")
profile:reset()
db:close()
```

The output is `messages  unread  needs replay` followed by `3  15  9  5`. The last number counts committed row changes. A field with only two values may still match most messages in production. Measure the actual distribution.

#pagebreak()
= Read the score

#image("figures/luapersist-5.svg",width:100%)

For each cohort, `samples` counts measured operations in each arm. The before and after fields are *totals*. Set `calls` to the number expected over the policy window. Use the same units across cohorts. Enter an explicit empty `writes` array for a read-only window. Missing measurements leave the candidate at `"needs replay"`.

Use equivalent disposable copies. Compare ordered results before timing. Keep transaction boundaries and providers identical. Measure read CPU and engine write bytes in separate passes. Budget initial build time, temporary disk, native memory and peak Lua allocation separately. A positive score is conditional on the supplied policy and data.

#pagebreak()
= Diagnose a missing relationship index

A query starts on contacts, but the missing index may belong to messages. This independent example asks which contacts have no unread messages. A simple index on contactId cannot answer the entire existence test from a key.

```lua
local persist = require("persist")
local profile = require("persist.tuner").new{minExecutions=1}
local db = persist.open(nil, {tuner=profile})
local contacts = db:create("contacts")
local messages = db:create("messages", {indexes={"contactId"}})
contacts:insert{id=1}
messages:insert{id=10, contactId=1, unread=true}

local quiet = contacts:whereNot("id",
    messages:where("unread", true), "contactId")
local ok, err = pcall(function() return quiet:toArray() end)
assert(not ok and tostring(err):find("PERSIST.NO_INDEX", 1, true))

local c = assert(profile:recommend()[1])
assert(c.collection == "messages" and c.missingRelatedIndex == 1)
assert(table.concat(c.definition.fields, ",") == "contactId,unread")
db:close()
```

The failed lookup is useful evidence. A missing index does not establish how many rows a working query would visit. Replay against an equivalent working implementation and validate the result before comparing costs.

== What to watch

#table(columns:(1fr,2fr),
  [*Signal*],[*Interpretation*],
  [`visited` and `returned`],[Compare candidates with delivered rows. A value of `false` for visits means unavailable.],
  [`relatedProbes` and `relatedCacheHits`],[Separate actual lookups, including misses, from reused answers.],
  [`emptyContinuationPages`],[The page spent its budget before finding a result. Continue while a token exists.],
  [`droppedQueries` and `unattributedRows`],[The observation is incomplete. Shorten the window or raise the limits within your memory budget.],
)

Start with the defaults of 128 query shapes, 32 write collections and three executions. Protect snapshots as schema information. After changing the schema, use `profile:reset()` to begin a fresh window. See the #link("developer.pdf")[developer guide] for replay, the HTML report and offline maintenance.
