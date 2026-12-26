#import "style.typ": *
#show: template.with("Handset SDK requirements", version:"Post-RC3")
= LP-H09  /  Opaque key authority
A trusted native issuer calls `lp_push_key` with an `LPKeyRef`. The SDK copies its device, profile, generation and authority epoch plus a provider context and callbacks. The host owns the context until every handle and reference expires. The host serializes access, validates the entire tuple, uses a distinct key per binding, and never reuses revoked epochs. The callback performs AES-256-GCM with fresh nonces and authenticates the frame header. Lua receives opaque userdata. Host key files remain a separate synthetic test facility.
```lua
local ok, db = persist.tryOpen(path, {
    provider = "tree", compression = "lz4",
    encryption = {keyRef = issuedReference}, cachePages = 256
})
```
The host must reject missing references before calling open. Invalid encryption options cannot select plaintext. Validation covers open, transaction entry, point and cursor reads, writes, commit and dispatch. On detected revocation the owner latches denial, purges cached pages and wipes transform scratch. Abort an active writer, close the owner and invalidate all outstanding application results at lock. Previously delivered Lua values cannot be recalled. Authority checks are synchronous. A lock notification must quiesce the owner even when it is idle.

== Rotation protocol
Freeze the source and drain work. Use a fresh destination and `persist.generation` with all collections, schema checks and application link verification. Bind the copy identity to the immutable source and destination generations. Resume only an exact match. Close both after verification. The service owns a durable active-generation pointer. Sync a temporary pointer, replace atomically, sync the directory and only then retire the old authority. On uncertain publication reconcile the pointer before allowing more writes. Never silently fall back to another key.

A synthetic host issuer receives random secrets over an inherited pipe. Test processes stop during copying, after verification, after preparing the pointer, after rename, after directory sync and after retirement. A fresh process reads the selected generation and verifies 400 records. Previous selections resume the copy. This tests process interruption on a host filesystem. Hardware key isolation, durable revocation, rollback resistance and physical power loss remain platform qualification work.

#pagebreak()
= LP-H10  /  Failure attribution
`tryOpen` and `db:attempt` preserve phase, certainty, reconciliation and the original category contract. The additional fields `code` and `cause` carry only recognized identifiers and categories. Unknown details become false. Do not expose raw provider text, payloads or paths.

#table(columns:(1fr,1fr,2fr),
 [Code],[Cause],[Response],
 [KEY_LIMIT, VALUE_LIMIT],[item],[Preflight encoded entries. Reduce or split the item.],
 [DIRTY_LIMIT],[dirty],[Reduce the atomic change set if business rules permit.],
 [CAPACITY, SPACE_LIMIT],[capacity],[Inspect the configured ceiling and reusable space. A contiguous allocation can fail even with free sectors.],
 [ALLOCATION],[memory],[Release optional memory and re-evaluate the transaction budget.],
 [AUTH],[authentication],[Stop access. Verify the binding and integrity through trusted recovery.],
 [DENIED],[denied],[Reacquire authority before reopening.],
 [IO],[io],[Check the medium and reconcile any uncertain publication.],
)
A failed mutation before commit reports an abort. Once commit begins the descriptor keeps `category="unknown"` and `reconcile=true` even when the cause is known. Reopen and inspect the durable operation identity before any retry. A partition fixture fails the second flush and confirms the row is present on reopen. Another forces a framed capacity failure and confirms the row is absent. Both commit errors require reconciliation. Dirty exhaustion and overlong key and value fixtures confirm zero surviving rows after abort.

`space().tailBytes` counts a possible tail reduction only. Use the actual volume limit, live pages, previous generation and reusable space together. No counter promises enough contiguous sectors for the next transaction.

#pagebreak()
= LP-H11  /  Layout admission
`db:capabilities().limits` reports native key and value bytes, dirty-page ceiling, allocation unit, format ceiling and configured capacity. The last two fields are `volumeBytes` and `limitBytes`. They describe encoded storage including metadata. The flags `framed` and `fixedMedia` identify the active path.

#table(columns:(2fr,1fr,1fr),
  [Path],[Unit],[Maximum],
  [Framed host file],[256 B],[8 MiB],
  [Framed partition],[512 B],[16 MiB],
  [Unframed tree],[4096 B],[128 MiB],
)
Each item permits 256 key bytes and 1728 value bytes. Each transaction permits 128 dirty pages. Limits include all relevant prefixes and encoded fields. The framed host path rejects a request one sector above its ceiling. Use independent partitions for datasets beyond one volume, with service-owned routing and recovery. Transactions cannot span owners.

```lua
local receipts = db:collection("receipt_history", {
    slot = 1, fields = {{"body", "bytes"}}
})
local check = receipts:preflight({
    id = ("\0"):rep(120), body = ("x"):rep(1500)
})
if not check.fits then return false, check.code end
```
Pass a maximal representative row to the registered collection. Include optional fields, largest encoded IDs and worst-case escaping. The SDK measures schema bindings, counts metadata, primary entry and indexes including covered values. It returns maximum encoded sizes, entry count and fit. If the encoder stops at a hard limit, incomplete is true and the partial sizes are lower bounds. Invalid schema or field types raise errors. Preflight neither reserves space nor predicts splits, journal cost, transaction memory or compression.

The classic receipt history prefix overflows with a 120-byte receipt. Binary layout admits even 120 zero bytes and accepts a 250-byte nonzero ID at the exact 256-byte encoded key boundary. A 1200-byte draft plus 512-byte reply occupied 1725 bytes. An interrupted eight-part photo replacement preserved every old part. A completed replacement survived reopen.

Two simulated 16 MiB partitions held 6000 records of 1500 synthetic payload bytes each under distinct generation keys. The copy resumed after 3000 rows. SDK verification and a separate full comparison after reopen passed. Each side occupied 12,433,920 live bytes. These are RAM-backed media fixtures, not physical eMMC results.

#pagebreak()
= LP-H12  /  Admission inside a writer
Use a bounded indexed equality on the current writer. A new read transaction would miss staged data. The writer path uses the provider's seek or exact-prefix cursor. A tokenized cursor retains opaque addresses and applies the provider's normal policy. Never grant a general seek capability just to satisfy this query.

```lua
local ok, result = db:attempt(function()
    return db:transaction(function()
        local candidate = contacts:where("name", incoming.name)
            :requireIndex():requireBounded(8)
            :select({"id", "active"}):first()
        if candidate then return candidate.id end
        contacts:insert(incoming)
        return incoming.id
    end)
end)
```

#table(columns:(1fr,2.3fr),
  [Writer operation],[Contract],
  [Ordinary reads],[Existing get, simple equality and scalar projections retain the provider's ordinary semantics. Configured exact counters include staged deltas.],
  [Advanced admission],[Require both `requireIndex()` and `requireBounded(n)` with an indexed equality prefix. Additional scalar equality filters are permitted. Scalar and named-field projections, first, any, count, each and toTable use the same visit budget. Use take to limit returned rows.],
  [Unavailable plans],[No pagination, continuation tokens, explicit ordering, ranges, arbitrary filter predicates or function projections on the advanced writer path. Existing policy grants still apply.],
)
One visited candidate costs one visit even if a residual filter rejects it. Finishing a full prefix may require a final probe. Budget exhaustion raises `PERSIST.BUDGET`, never a successful miss. A failed advanced visit marks the writer for abort even when the caller catches the error. Application side effects in visitors cannot be rolled back. A visit ceiling bounds logical candidates. It cannot bound a provider's internal sorting, I/O or time.

Tests observe a pending insert, a changed secondary key and a deletion. Both caught and uncaught exhaustion leave the earlier insert absent after restart. Encrypted native, mapped, SQLite, memory, file and the protected LMDB test adapter passed. Production policy can still deny specific projections.

#pagebreak()
= Matched encrypted workload
Medians and inclusive quartiles in milliseconds. Base is the original encrypted adaptive cache. Step compares each build with its immediate predecessor. Negative percentages mean less elapsed time.
#include "handoff-tables.typ"

#pagebreak()
= Interpretation and reproduction
The final run took 45.36 ms versus 46.16 ms originally. The small timing differences do not establish a speedup. Peak tracked Lua memory rose 16.09 KiB and native peak rose 72 bytes on this host. The Cortex-M33 cross-build measured 106,844 bytes for the tree owner and 12,896 for the frame context before the 616-byte Mbed TLS GCM context. Those are structure sizes. No STM hardware or PSRAM latency was measured.

== Design
Apple silicon, Lua 5.5, compact records, LZ4, AES-256-GCM, 256-page ceiling. Five cumulative builds ran ten times each in rotated and reversed order. Each process copied the same 100,000-message seed and measured four sets of 4000 primary reads plus 100 committed edits. The repeat pass revisits the recent 4096 keys. The wide pass strides across the full database. Seed, open, validation and restart are outside the mixed timings. All processes confirmed their edits after reopen. The original uses the synthetic file key. Later builds use the opaque host issuer. Neither fixture is a production key store.

The isolated call trials use eight rotations in fresh processes. Open includes closing and reopening a 30-row store 150 times. Other trials repeat 1500 times. Failure rejects an oversized encoded value inside an attempt. Limits returns capabilities. Preflight checks a 1500-byte indexed message. Ordinary and writer both find a pending row using an indexed scalar projection. Only writer enforces the one-visit admission budget. Its additional 3.02 microseconds buys a hard stop on exhaustion. Numbers include Lua call overhead. RSS, Lua and native peaks overlap and cannot be added. The two 16 MiB test partitions are touched only in separate correctness tests.

== Reproduction
Use the matching SDK root with staged storage dependencies, native SQL objects, RC3 fixtures, Lua and Homebrew OpenSSL and Zstandard. Use a matching handset checkout for protected tests. The replay script reconstructs historical sources in the build directory and checks their digests.
```sh
python3 scripts/handoff-replay.py
python3 scripts/handoff.py h12
LP_SANITIZE=1 python3 scripts/handoff.py h12
python3 scripts/handoff-bench.py
python3 scripts/handoff-results.py
typst compile docs/handoff.typ build/handoff/handoff.pdf
```
The table generator refreshes the numbers. The prose describes the saved run. Regression coverage includes native crash points and replay, fixed media, cache lifecycle, six SDK backends, protected RC3 workloads and NuttX simulator interoperability.
