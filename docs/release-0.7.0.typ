#import "style.typ": *
#show: template.with("LuaPersist release notes", version: "0.7.0")

= Upgrading to LuaPersist 0.7.0

The existing catalog, index encoding and published root format are
unchanged. Keep using `db:create` for declarations and `db:collection`
for lookup. Bulk operations still commit atomically by default. Only a
`job` option selects progressive commits. The native module and Lua SDK
should be built from the same checkout.

== Where the changes help

- A compact update that leaves index fields, covered values and counts
  untouched can use the direct patch path. Updates that change the key
  still have to maintain the secondary tree.
- Supported RAM32 encrypted file writers with an explicit dirty-page
  budget can hold unpublished frames inside the existing pool. This
  helps when a transaction visits the same index pages repeatedly.
  Small independent commits still write the changed pages each time.
- Bounded compound windows and compact primary-key batches can execute
  in native code. Use `getMany` with up to 256 IDs. The bound protects
  the result allocation. The bulk writer can process larger inputs.
  Protected reads continue through their authorization checks.
- Point-only restricted sessions can skip loading the query planner.
  Always test your policy, schema, rows and peak delivery size in the
  target session. Lua and native memory are separate budgets.

== Matching rows and tuning indexes

For unordered equality filters, an exact primary key can locate the row
even when an indexed filter precedes it. The remaining predicates still
apply. An update by ID can avoid scanning a large collection. Ordered
queries keep their existing order rules.

For a compact integer pair, the native writer can group index edits when
repeated spills would rewrite pages. The buffer shares existing scratch
space. Measure the write counters for your own key distribution. A larger
dirty-page budget can help a desktop workload. Keep the handset limits
in place on constrained targets.

Use the opt-in tuner to identify scans, then use the query advisor to
compare candidates on a disposable copy. Include the cost of writes
before adding an index. See the #link("developer.pdf")[developer guide]
for matched replay and the report generator.

== Offline work

Use #link("index-rebuild.pdf")[offline secondary index maintenance] for
listing, read-only integrity checks, rebuild and verification. To yield
during a long capacity scan, use `preflight = true` on a native request.
An incomplete preflight restarts after a close. After the job marker
commits, the job is resumable. The optional `adaptive = true` controller
adjusts subsequent checkpoint sizes within row and byte limits.

On journalled stores, register the same rules and call
`resumeReactions()` before maintenance. Drain any queued work before
starting. On final callback failure check the reported publication and
commit state before starting another operation.

== Deployment

See the #link("developer.pdf")[developer guide] for packaging, write
counters and tuner replay. `make tree-only` checks the independent
`LP_NO_SQLITE` binding and rejection of SQLite opens. A default host
build retains optional SQLite modules for comparison and compatibility.
Use the firmware link evidence and the actual delivery inventory when
producing a device SBOM. The host inventory describes a different build.

Measurements on a host and simulated
flash do not establish board-level endurance or power-loss behavior.
