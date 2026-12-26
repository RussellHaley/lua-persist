#import "style.typ": *
#show: template.with("0.3 candidate contract", version: "0.3 RC1")
= An inbox with a work ceiling
#note[This report preserves RC1 measurements. For RC2 use the RC2 rockspec, the updated developer guide and the separate write traffic and unread counts report. The RC2 archive includes a new source manifest and historical RC1 reproduction patches.]
Candidate 0.3-rc1 targets a 12-thread inbox within 64 candidate visits at any depth of a 100,000-row history. The SDK keeps the existing 0.2 storage formats. Compound indexes add an explicit versioned schema extension. Opening a collection with a different declaration must fail. Use a separate verified copy for upgrades.

```lua
local p=require("persist")
local db=p.open(nil,{scope="demo"})
local threads=db:collection("threads",{indexes={
    "peer",{name="inbox",fields={"account","archived","activity"}}
}})
threads:insertMany(36,function(i,r)
    r.id,r.peer,r.account=i,i*10,1
    r.archived,r.activity,r.unread=false,i//3,i%2==1
end)
local inbox=threads:where("account",1):where("archived",false)
    :orderByDescending("activity"):thenByDescending("id")
    :select({"id","peer","activity","unread"})
    :requireIndex():requireBounded(64):withStats()
local first=inbox:page(12)
local second=inbox:after(first.next):page(12)
local back=inbox:before(second.previous):page(12)
assert(first.rows[1].id==36 and second.rows[1].id==24)
assert(back.rows[1].id==36 and second.stats.visited==13)
local batch=threads:getMany({24,404,24})
assert(batch[1].value.peer==240 and not batch[2].found)
assert(batch[1].value~=batch[3].value)
db:close()
print("PASS inbox example")
```

A compound index stores its fields in declaration order followed by a unique primary ID. Equality consumes the leading fields. Order uses the remaining fields with uniform direction, then ID in the same direction. An explicit ID tie breaker is optional. Mixed directions and ambiguous unsupported plans fail. A primary order call replaces earlier ordering. Keys sort as unsigned bytes, with false, signed integers, strings and true ordered by their type markers. Strings are bytewise. Missing indexed values are invalid. Applications own text normalization.

The page size is 1 through 128. Do not combine take with page. The work budget counts candidate entries, rejected rows and lookahead. Failure reports an error rather than a partial page. Execution counters are opt-in. Opaque continuations are confined to one open handle, collection, schema, query, direction, session scope and revision. No reader survives a call. Writes invalidate tokens. Nonserializable callbacks are rejected for paging.

#pagebreak()
= Where the index pays for itself
The hot path is twelve active conversations for account 1. In the host comparison, the native tree read 17 uncached 4 KiB pages on first access with the new index, down from 1,721. That is 68 KiB versus 6,884 KiB of engine reads. The API visit count is independent of those physical page reads.

#table(columns:(1fr,auto,auto,auto,auto,auto,auto),inset:4pt,
[Store / SDK],[Rows],[First µs],[p50 µs],[p95 µs],[Max µs],[Lua KiB],
[Tree 0.2],[1k],[1,047],[969],[1,047],[1,101],[470],
[Tree RC1],[1k],[104],[73],[122],[195],[492],
[LMDB 0.2],[1k],[5,701],[1,782],[1,880],[3,966],[450],
[LMDB RC1],[1k],[104],[79],[105],[131],[477],
[Tree 0.2],[100k],[108,540],[108,921],[110,251],[110,446],[7,712],
[Tree RC1],[100k],[130],[99],[125],[153],[495],
[LMDB 0.2],[100k],[193,436],[194,669],[196,779],[196,818],[7,833],
[LMDB RC1],[100k],[121],[83],[88],[135],[483])

The baseline uses the local pre-SDK Lua layer, one peer index, a filtered projection and Lua sort. RC1 adds the inbox index and a seek with lookahead. Both use the same native binaries, deterministic rows, compact binary layout, provider defaults, batches of 40, no encryption or compression and a fresh process per case. First means after close and reopen with a potentially hot OS cache. Warm samples number 100 for 1k and 21 for 100k. The harness compares all twelve IDs. This measures the change in application strategy. The original phone binary was not benchmarked.

== Write cost and memory
On 100k rows the tree load rose from 0.76 to 3.28 s, reopen from 2.63 to 3.84 ms, and file size from 8.92 to 13.11 MiB. Engine writes rose from 68.1 to 528.2 MB, or 7.76 times as much traffic. Relative to 21 encoded primary bytes per record this is 32.4 and 251.5 times respectively, including metadata, indexes and copy-on-write. These figures exclude controller amplification. The new schema also loses the single-index fast insertion path. Limit indexes to measured needs.

Lua peaks cover loading through the read loop, including modules and garbage. Tree process high water fell from 12.6 to 3.4 MiB. LMDB rose from 19.1 to 24.9 MiB with the larger mapping in use. RSS includes Lua and mapped pages. It cannot isolate native allocations. LMDB byte counters were unavailable.

== Separate operations on the RC1 tree at 100k
Median times in µs for 50 dispersed batches, with identical result wrappers, were 12.1 to 9.5 for 12 IDs, 115 to 97 for 64 and 492 to 408 for 256. The latter saves 17% with a single read transaction. For a contiguous export see the separate storage study. An ordered native window avoids a separate key lookup per supplied ID.

Changing one visible timestamp took 169 µs median over 100 writes. Dispatch of the live 12-row projection took another 119 µs median and 176 µs p95. An exact unindexed unread count took 196 ms median over ten runs. Keep that count out of the keypad path. An indexed count still visits matching entries. A local derived badge needs explicit reconciliation and its own write budget.

#pagebreak()
= Correctness at depth
Every provider below returned the same 18,462 matching rows from 100,000 threads with tied activity times, unequal accounts and archived rows. Each traversal checked 1,539 forward pages and 1,538 pages back against an independent sort, including all four projected fields. Every run visited 39,993 entries, fetched as many primaries and decoded 839,853 encoded bytes. The maximum was 13 entries per page. A sparse peer filter exhausted 64 visits as required.

#table(columns:(1fr,auto,auto,auto,auto,auto,auto),inset:4pt,
[Provider],[First µs],[p50 µs],[p95 µs],[Max µs],[Lua KiB],[RSS MiB],
[LMDB],[183],[91],[175],[3,796],[1,331],[25.0],
[Tree],[187],[103],[153],[351],[1,367],[4.45],
[SQLite KV],[129],[101],[168],[341],[1,367],[4.63],
[Mapped],[188],[97],[142],[237],[1,367],[17.4])
The full walk includes reference IDs and timing arrays in peak memory. The SQLite heap high water was 148,928 bytes. Host scheduling and concurrent tests can affect tails. Use the paired comparison for first-page costs. These tests do not qualify physical flash or an STM processor.

== Capability matrix
#table(columns:(1fr,1.2fr,1.7fr),inset:4pt,
[Effective provider],[Ordered API],[Implementation and limits],
[Memory / file],[Both layouts],[Sorted directory built on open and commit. Small fixtures only.],
[LMDB],[Both layouts],[Range cursor with strict restart. Host benchmark map 256 MiB.],
[Tree / mapped],[Both layouts],[Native seek, space and idle maintenance. Existing fast windows remain separate.],
[SQLite KV],[Both layouts],[Ordered BLOB keys. Phone VFS allows one open main database.],
[Protected handset],[Unavailable],[No seek or opt-in. Opaque equality tokens have no meaningful prefix order.])
All six stock providers passed both layouts in the contract suite, random window replay and a resumed copy. SQLite used an in-memory source because of the VFS limit. SQLite KV differs from directly querying the phone application's SQL tables. The advanced planner uses portable projection over provider seeks. No compound covering acceleration is claimed.

== Handset handoff
The current repository inventory has 66 query calls across 11 methods and 28 explicit transactions in handset and import sources. No live UI subscriber was required for this exercise. The actual protection wrapper was loaded against an empty disposable store. Prefix, interval and compound requests failed before writes. The test exercises capability denial only. It does not exercise the record encryption service. Keep the existing dependency pin. The phone session needs reviewed index disclosure rules, authenticated reads, approved seek semantics and session expiry tests before adopting this path. Start with Messages, then Contacts and Flow. Retain substring search and verify blocking, deletion, restart and redaction.

#pagebreak()
= Reproduce and pin RC1
Use the local archive as the candidate source. No remote release or phone configuration change is implied. RC1 needs Lua 5.4 or 5.5 with the supplied modules, including ranges and optional rebuild. LMDB uses 0.9.33 at the pinned commit in the build script. The benchmark alone expands its map to 256 MiB. The native host provider uses the handset SQLite amalgamation and prototype VFS. Set PHONE_ROOT to the read-only phone checkout. The simulator needs its NuttX and apps revisions and Python environment. Transform tests also use the pinned LZ4 source, OpenSSL 3 and Zstandard. The host build uses a C toolchain, pkg-config, Git, LuaRocks, Python 3, pexpect, patch and Typst.

```sh
shasum -a 256 -c build/sdk/sdk.sha256
make sdk
make verify
make lua32
make seven-check
bash scripts/transforms.sh
python3 scripts/seven-replay.py compat
make docs
```

Verify supplied manifests before regenerating them. Check lmdb.sha256 relative to the SDK after dependency staging and phone-inputs.sha256 relative to the phone checkout. The SDK manifest covers runtime modules, native sources, build scripts, contract fixtures, Makefile and RC1 rockspec. The runner reconstructs the baseline in a private directory. CSV files in build/sdk retain the paired read and memory summaries, operation distributions and full-walk totals. Negative counters denote unavailable measurements. Timing columns in the paired files use nanoseconds and the full walk uses microseconds. The PDF records the delivered run.

== Verification record
Host Lua 5.5 passed both layouts on six providers. Lua 5.4 sanitizer checks included the LMDB and native tree contracts. Tree and SQLite passed binary contract runs under 32-bit Lua arithmetic and the NuttX simulator. The test logs include model, observer, recovery, transform, media and historical compatibility checks. Five persistent providers passed a bidirectional 0.2 to RC1 to 0.2 data check for both layouts. The test uses common compiled adapters and different Lua layers. The randomized observer fixture checks membership, positions, updates, relative moves and count after each dispatch and tests a 100-write stall.

== Remaining gates
No field deployment, modem, secure record integration or physical eMMC, SD or NOR test was performed. No native heap attribution is inferred from process RSS. The storage report covers the block transport contract and software checksum results. Before cutover, pin the reviewed inputs, rerun normal and sanitizer suites on disposable phone profiles and verify security expiry, authenticated indexing, search parity, deletion and rollback. Use a separate release decision for the handset.
