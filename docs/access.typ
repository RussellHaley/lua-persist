#import "style.typ": *
#show: template.with("Trusted persistence requests",version:"LP-H13–15")
= Request and policy contract
Use one service-owned connection per open profile generation. The trusted service supplies authorization, request validation and the key reference. Only return detached results to applications after a successful request. A Lua module cannot isolate hostile code sharing the interpreter, debug API or provider access.

```lua
local owner = persist.open(path, {
    provider="ptree", layout="binary", compression="lz4",
    encryption={keyRef=lease}, policy=guard
})
local ok, result = owner:request(binding, function(db)
    local c = db:collection("items", schema)
    return c:getMany(ids)
end)
owner:close()
```

- Supply methods on guard. `authority()` returns the nonempty generation string fixed at open. `authorize(plan, binding)` must return true for each grant. `valid(binding, phase)` must return true while the request is current. Omit valid only for a profile-only service. Use fresh, non-recycled generations. No token or principal is persisted.
- Check collection and schema together. Schema is the canonical binary declaration. Point includes id, including each batch member before lookups. Write includes mutation (insert, update, delete), id, phase (intent, actual) and unordered top-level field names. Delete intent has no supplied fields. Authorize before for internal existence checks. Actual includes removed fields and excludes unchanged fields. Support writeIndex separately. Never log plan data.
- Authorize query operations and project, iterate and fetch plus each candidate point. Denial aborts the result. For callbacks that consume rows, require full access to the callback inputs. Each already consumed row cannot be recalled. Keep callbacks private and side-effect free. Cursor revalidation occurs per candidate. Provider work within a single call can take longer, including construction of a memory cursor.
- One request permits one committed transaction. Use transaction for multiple edits. Revalidate at commit and delivery. Check result certainty and reconcile any committed or unknown error before deciding what to do. Never replay automatically. A failed delivery suppresses the return value. Do not send results from inside the callback.
- Page tokens, query wrappers and observers expire at callback exit. Dispatch within the request. A later request must start a fresh query. The owner exposes capabilities, request and close. The request exposes collections, transactions, dispatch and separately authorized maintenance. Use explicit updates. Draft proxies, durable reactions, raw access and journal mode are outside this interface.
- Inspect `owner:capabilities().policy`. Checked projection and covering reads keep the original visit budget. Native windows, fused lookups, direct writes and aggregate slots are disabled. Custom providers must expose canonical SDK keys. An existing provider with its own authorize callback cannot also be decorated. A legacy provider may opt into row checks with rowPolicy=true on its trusted environment. This alone does not provide request isolation.

#pagebreak()
= Mac host cost before LPS3 consolidation
#table(columns:7,inset:3pt,
[Mode],[ms],[Hot µs],[Wide µs],[Edit µs],[Lua KiB],[RSS MiB],
[Plain],[45.87],[1.08],[3.04],[151.83],[488.44],[6.98],
[Rows],[58.13],[1.75],[3.73],[156.42],[506.50],[7.03],
[Decorated],[69.10],[2.12],[4.17],[165.50],[547.18],[7.20],
[Bound],[71.08],[2.21],[4.29],[167.04],[548.69],[7.16])
All four modes use encrypted LZ4 native storage and peak at 1134.16 KiB tracked native. Plain has no policy. Rows uses the trusted custom adapter with row checks. Decorated uses the stock provider behind a private service with a profile grant. Bound adds request validation. Callbacks allow all operations and perform no external I/O. These are incremental API configurations. They include differences in wrapper and request setup.

Twelve rotated runs each use the same 100,000-row seed, 16,000 gets and 100 committed edits. Medians of trial totals and within-trial p50 are shown. Decorated and bound batch reads in one request and open a request per edit. Run `python3 scripts/access.py bench` with the native study dependencies. Use the pre-consolidation source for these LPF1 figures.

Contract tests cover both record layouts on memory, file, SQLite, LMDB, mapped, encrypted tree, LPS3 and a custom provider. They include denied batch members, rollback, cache and covering reads, stale pages, observers, scan cancellation, maintenance and loss at either side of commit.

== Current encrypted default
The same 12-rotation benchmark on the consolidated LPS3 writer measured 50.21 ms without policy, 62.43 ms with row checks, 73.69 ms with the decorator and 75.60 ms with request validation. The last mode used 549.69 KiB Lua, 1134.17 KiB tracked native and 7.20 MiB RSS. Hot, dispersed and edit medians were 2.25, 4.98 and 177.08 µs. The service now also rechecks the native key lease immediately before returning buffered results.

== Single-open startup
Read `owner:capabilities().limits` once on the trusted connection. Within a startup request use `db:collection(name, schema):preflight(maximumRow)`. Require a successful request and a true fits field. The same owner can serve later application requests. The tests cover accepted and oversized classic and binary records without inserting the supplied row.
