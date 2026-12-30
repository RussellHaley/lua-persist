#set document(title: "LuaPersist | Index maintenance review")
#let ink = rgb("#183048")
#let teal = rgb("#00695e")
#set page(paper:"us-letter", margin:(x:0.85in,y:0.85in),
  header:text(9pt,fill:teal,weight:"bold")[LUAPERSIST   /   ROADMAP 02 #h(1fr) INDEX MAINTENANCE],
  footer:text(9pt,fill:ink)[SOURCE REVIEW    /    9c0c5d0 #h(1fr) #context counter(page).display("1 / 1",both:true)])
#set text(size:11pt,fill:ink)
#set par(leading:0.6em)
#show heading: it => text(fill:if it.level==1 {ink} else {teal},size:if it.level==1 {21pt} else {14pt},it)
#show raw: set text(size:9pt)
#let note(body) = block(width:100%,inset:10pt,fill:rgb("#eaf5f2"),stroke:(left:2pt+teal),body)
= What can safely ship first?
#note[*Start with an independent, resumable audit of a frozen store.* Use it to qualify offline replacements before adding online repair. A successful collection copy can still leave an unreadable index. A row limit on copying leaves the final verification cost unbounded.]

This review covers phase 2 of `docs/roadmap.typ` at published revision
`9c0c5d08153a777098e7121fc2bbe2191666f121`. Pages 1–2 describe source and existing fixtures. Pages 3–6 propose work and validation. No new runtime results are claimed. The encrypted RAM32 profile permits one tree owner. Neither offline helper can keep two such trees open together.

== Registration fixes the stored layout
`persist/init.lua:170–238,453–511` builds the collection declaration, checks cached bindings and records schema and name metadata on first insertion. Classic declarations encode scalar indexes plus optional compound definitions and counts. Binary declarations bind a slot, field layout, codec, version, indexes, cover data and counts (`persist/packed.lua:148–181`). Registration alone does not populate a new index over old rows.

Reopen with the same declaration. Changing a persisted definition can raise `PERSIST.SCHEMA`. To add, remove or redefine an index today, declare the desired schema in a fresh destination and copy the data. The upgrade fixture in `spec/cost/upgrade.lua:16–36` rejects an in-place change, then copies to a compact compound index with counts and compares the first page. The maintenance flag advertises provider compaction. Online create, drop and reindex are absent (`persist/init.lua:339–344,626–630`).

== Three meanings of refresh
+ *On each write*, the SDK derives old and new keys, removes obsolete entries and writes changed references or covering payloads. It stages count deltas and flushes them with the data and revision. Unchanged keys may be skipped. Rewriting a row is therefore unreliable as a repair strategy. See `persist/init.lua:243–260,473–511,585–615` and `persist/counts.lua`.
+ *Incremental repair* would bring a known earlier index up to a specified committed revision. It needs complete change coverage, including deletions and old key values. The SDK has no general replay protocol for this purpose.
+ *Reactive refresh* marks subscriptions on a changed collection dirty after commit. Dispatch evaluates views or sends invalidations. Coalescing and pause can request resynchronization. These callbacks cannot reconstruct a complete write history (`persist/observe.lua:95–133,270–282,300–325`).

#pagebreak()
= What offline recovery proves
== One collection
`persist/rebuild.lua:5–44` requires distinct, idle, seekable handles, matching names, no policies, empty queues and an isolated target without journal, rules or subscriptions. The caller guarantees exclusive ownership and a unique stable generation. Distinct handles alone cannot prove separate backing stores.

A call seeks strictly past the saved primary key and copies up to 20 rows by default, capped at the smaller of 100 and the target change limit. Inserts and `!rebuild1` commit together. The marker binds the generation, source revision, formats, tags and schemas, plus progress and expected target revision. Reopen with the same inputs. A changed revision can reject continuation, but a cached handle revision provides no cross-process snapshot.

The last call compares every source row with a destination point read and checks totals. A missing secondary key can escape this check. `spec/sdk/rebuild.lua` exercises 27 rows in batches of seven, a failed insert at ID 10, rollback to seven, persistent target reopen, a compound lookup and changed generation or source. The SQLite case reads from memory. This fixture simulates an exception, not power loss.

== Related collections
`persist/generation.lua:4–95` checkpoints an ordered manifest of 1–64 collections under `!generation1`. Its terminal pass adds expected key and value checks, scans x/y/z prefixes for excess entries, compares predicate counts and calls a trusted link validator. It shares `indexKeys` with the writer through `_verifyEntries` (`persist/init.lua:262–275`). A shared encoding defect can survive both. Verification restarts in full after interruption.

`spec/rc3/generation.lua` and `docs/rc3.typ` H07 cover 300 LMDB rows, three reopen interruptions, manifest and identity changes, bad links and a deleted index entry. The archived median for copy and verification was 12,327.1 µs across three processes (`docs/rc3-isolated.typ`). This historical host study does not qualify encrypted LPS3. `persist/upgrade.lua` adds catalog checks for legacy conversion. `persist/migrate.lua` is a separate copy helper without a durable resume marker.

== Provider limits
Host regression schedules memory, file, tree, mapped, SQLite and LMDB through `platform/host/check.sh` and `scripts/test.sh`. Seek comes from `persist/providers/{memory,native}.lua` or `native/lp_lmdb.c`. Memory copies maps on writes and sorts cursor keys. File also alternates whole snapshots. Memory cannot recover after process exit. Never infer a fixed byte cost from a row cap. Custom providers are excluded by the seek and policy gates or explicit checks. Keep protected data under its existing policy.

#pagebreak()
= First release · verified offline replacement
#note[*Proposed acceptance rule.* A candidate becomes eligible only after an independent audit at a fixed source revision succeeds again after reopen. Keep the source authoritative on every error, cancellation or ambiguous commit.]

== 1. Build a read-only auditor
Walk primary keys without consulting the index under test. Check decoded IDs against physical keys and compare both stores by ID and canonical row content. Derive expected scalar, compound, compact and covering entries from the public schema using an independent reference encoder. Include tied values, signed IDs, string boundaries and the compact empty-reference case. Recompute counts and validate application links.

For each stored index entry, resolve its primary row. Reject malformed keys, orphans, wrong sort tuples, wrong cover bytes, unexpected namespaces and excess entries. Cross-check ordered query results against independently sorted primary fixtures. An equal total can hide one missing and one extra entry.

*Acceptance.* Inject each fault separately, then swap two references while preserving cardinality. Exercise both layouts where supported, empty schemas, zero rows, the last row deleted, exhausted capacity and mismatched catalog slots. Verify that a corrupted index cannot validate itself. Run the audit without changing the store revision or firing a callback.

== 2. Bound every phase
Persist a versioned maintenance record outside the logical row namespace. Bind store identities, manifest and schema versions, source revision, destination revision, phase, prefix, last complete key, partial counters and failure reason. Track copy, primary audit, index audit, link checks and reopen validation separately. A checkpoint must never point past durable work. Use dedicated metadata transactions because `persist/init.lua:587` aborts writes without pending data or journal work.

Budget rows, key visits, encoded bytes and temporary memory per step. Charge fan-out and link reads. Split large groups with a sub-position or return an explicit oversized-item error without looping. Yield between transactions. Reserve candidate, old store, journal, checkpoint and provider overhead before starting. Stop before exceeding the scratch quota. Classify providers that copy an entire map as unsuitable for strict memory bounds.

*Acceptance.* Resume with budgets of one and at the change cap. Kill before and after each checkpoint, during final audit and after reopen. Reject changed manifests, stale generations and truncated markers. Compare resumed output to a clean build. Include an empty source. Neither current helper persists a marker before the first nonempty batch. Measure maximum visits and bytes per call, including the last call.

#pagebreak()
= Online maintenance · proposed protocol
== 3. Publish and retire offline first
Fence writers and drain active readers. Recheck authority, source identity, catalog completeness, links, tombstones, outbox and pending journal state. The SDK returns a verified candidate. The host coordinator durably switches one active-generation pointer and reopens it. Retain the prior store until readers release it and rollback requirements expire. After new writes, reconcile before rollback. Never silently switch to an older data set.

*Acceptance.* Cut power around pointer persistence and retirement. Reopen exactly one fully validated generation. Test index creation, replacement and removal, stale edit handles, an unresolved job and a failed reopen. Preserve access controls and encryption for every scratch copy. Fail closed on uncertain authority.

== 4. Add incremental catch-up behind a capability
Begin with one serialized writer and a stable snapshot at revision R. Atomically enable capture at that boundary. Build a hidden index from the snapshot. Commit each subsequent transaction with an ordered delta containing old and new keys, cover changes, count changes and deletes. Include transaction boundaries, sequence and generation. Capture bulk and reaction writes too. Reject unsupported writers or providers without snapshot and atomic capture guarantees.

Apply complete transactions in order, atomically advancing a replay watermark with the candidate changes. Detect gaps, duplicate delivery and stale schema. On lost history or a full log, abandon the candidate and preserve the live index. A known corrupt base requires a fresh build. Bound snapshot retention, log size, retry count and writer stall. Discard and restart if the snapshot cannot survive reopening.

Audit a stable candidate against primaries at the same watermark while capturing later writes. Independently check every subsequent delta against its committed row transition. Briefly fence writes, drain the bounded tail, verify the final watermark and atomically publish the catalog mapping. If independent tail validation is unavailable, require a frozen full audit. Drop by removing planner visibility first and reclaiming keys after reader release.

== 5. Protect callers
`persist/ranges.lua:257–260,325` binds tokens to context, direction, query and revision. Add a catalog epoch for plan changes. Reject stale continuations, reauthorize and recover focus by ID on a fresh page. Suppress synthetic row events and reaction jobs during maintenance. Replan affected views once at publication and request one resync. Keep unrelated views quiet.

*Acceptance.* Interleave inserts behind the scan, key moves, cover-only updates, delete/reinsert, aborts, log gaps and concurrent page reads. Compare every cutover with a frozen oracle. Extend `spec/sdk/{contract,reactive}.lua` and `spec/rc3/focus.lua` for token rejection, paused observers, budget exhaustion and duplicate delivery.

#pagebreak()
= Reproduction and measurement
#note[*Deferred until the benchmark window is free.* Run sequentially in a disposable checkout with fresh stores and disposable keys. These commands describe existing checks. The maintenance study below still needs a driver.]

== Existing checks
```sh
git rev-parse HEAD
git status --short --branch
make doctor
make test
make regression recovery
make verify
```
The host regression includes the single-collection fixture. Recovery exercises provider faults separately. For the historical generation case use the macOS simulator prerequisites in `scripts/rc3-build.sh` and the handset sources under `PHONE_ROOT`. Run the following separately from all other trials.
```sh
bash scripts/rc3-build.sh
python3 scripts/rc3.py generation
```
== Matched controls
Run each command to completion on an idle powered host. Repeat on clean baseline and candidate revisions, saving each run directory before reuse. Compare the saved pair directly as well. The compare target uses published evidence.
```sh
make benchmark-quick
make benchmark-full
make benchmark-compare
make benchmark-sdk
```
Keep contract v2 unchanged (`benchmarks/specification.typ`). Require 98 fresh processes and 2,940 summaries across both sizes and seven rotations. Preserve environment, raw trials, summaries and SDK lifecycle CSV. The archived `benchmarks/results/latest/environment.json` identifies ae24745. Its CRUD trials provide context only. Rerun matched controls after the getMany work so that both arms use the same read implementation.

== What these checks leave open
Host regression does not run the RC3 generation case through every provider or prove loss of power during a rebuild. Add the new audit and publication fixtures to the host matrix. Run the pool-specific cases in a separate process against the actual pool module. Verify a negative second open, protected scratch cleanup, checked shutdown, reopen and rejection after key revocation. Qualify the storage barrier and reset path on hardware before deployment.

#pagebreak()
= Measuring with one tree owner
#note[*Feasibility gate.* The optional RAM32 build claims one static 384 KiB pool atomically (`native/tree.c:391–418`). A second open must fail with `PERSIST.ALLOCATION` in `spec/ram32/check.lua:13–23`. The two existing helpers need simultaneous source and target handles. Cross-provider success cannot establish this matched result.]

== Prototype the offline path first
Freeze the source. Open it read-only at the coordinator level, check its identity and revision, seek from the last committed position and read a bounded batch. Close and release the source before opening the encrypted target. Commit the batch with its checkpoint, then close the target. On interrupted acknowledgement, read the target checkpoint first. Stop on a failed close. Limit and clear retained data between opens, including decoded Lua rows. Do not spill plaintext to disk.

For verification, alternate the same way with bounded expected entries, then reverse the direction for orphan checks. Include open, close and cache warm-up in totals. Test maximum batch bytes and authorization expiry between opens. Record resets of cumulative counters across handles. An online prototype instead needs a separate index namespace within one tree, transactional catalog routing and a stable snapshot or an equivalent proven capture protocol. Keep online support disabled until these exist.

== Separate maintenance study
Use encrypted native LPS3, AES-256-GCM, LZ4 and the adaptive 32-page cache. Assert effective cache and 34 dirty pages as in `benchmarks/workloads/bulk.lua:63–72`. Match build flags, pool, durability, schema, body distribution, ID schedules, 25-row seed commits, queue work and reopen checks. Use 10,000 and 100,000 messages. Rotate fresh processes through a no-maintenance control, alternating offline copy, single-tree rebuild and incremental catch-up once available. Run four rotations twice and retain paired raw samples. Use the proposed alternating handles and a journal-free scratch target for offline copy. Never count the copy as a journal migration. Hold the mutation trace fixed. Vary batch size, writer rate or subscriber count one at a time.

Report build, audit, replay, writer pause and recovery times separately. Include p50/p95/p99, maximum and sample counts for step latency, indexed reads, latest 20, random 100, getMany, CRUD and dispatch. Record lag, callbacks, resyncs, cache misses, live and reserved RAM, Lua heap, RSS, peak scratch and final disk. Divide engine bytes written by logical mutation bytes for matched writes. For a pure build report bytes per indexed row. Flag unsupported counters and sparse tails. Reject any correctness failure before comparing performance.

Record foreground completion time including blocked writes. For the offline arm, queue the same scheduled writes until reopening and include drain time. Verify the final state against a serial reference after replay. Record peak combined length of source, target and log, plus temporary files, before retirement. Report scratch above the initial store size separately.
