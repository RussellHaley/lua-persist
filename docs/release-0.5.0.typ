#import "style.typ": *
#show: template.with("Upgrade to 0.5.0", version: "0.5.0")

= LuaPersist 0.5.0

Version 0.5 separates catalog creation from lookup. `db:create(name, opts)` commits the schema and returns a collection. `db:collection(name)` loads the stored schema and returns a collection handle without writing. The handle supports normal authorized writes. `db:collection(name, opts)` now raises `PERSIST.COLLECTION_OPTIONS` on an ordinary owner.

== Migrate application code

#table(
  columns: (1fr, 1.45fr),
  table.header([*Old declaration site*], [*0.5 call*]),
  [First-time setup], [`local c = db:create("items", schema)`],
  [Open a store that already has the collection], [`local c = db:collection("items")`],
  [Look up a registered collection in a transaction], [`tx.items` or `db:collection("items")`],
)

Persisted classic and binary schemas are reused as stored. There is no catalog rewrite on lookup. An empty declaration from 0.4 that never had a successful insert may have no stored catalog entry. Explicitly create that collection during trusted setup. A collection created in 0.5 remains in the catalog even when empty. Existing names fail with `PERSIST.COLLECTION_EXISTS`. Missing names fail with `PERSIST.UNKNOWN_COLLECTION`.

A classic collection can omit options. A compact binary collection still needs its slot and field declarations at creation. Create outside other write transactions. A successful creation advances the database revision, which can invalidate paging tokens and recorded bulk job checkpoints. Provision collections before starting jobs. The older KV methods `open_or_new_db` and `open_database` retain their legacy interface.

== Protected owners

Provision the catalog with a trusted owner using the same provider, layout, and encryption settings before enabling restricted requests. The protected request API accepts the collection name only. Private and Sensitive still check the stored schema against the trusted declaration and enforce the projection and write allowlists. Creation is unavailable inside restricted requests.

== Verification

Run `make rc5-roundtrip` with local tags `v0.3.0rc5` and `v0.4.0` to verify both write directions on shared data and legacy reaction journals. Run `make verify-clean` for provider, security, crash recovery, and benchmark smoke checks. Back up production data before upgrading. Pending 0.4 jobs and streamed reactions remain subject to the 0.4 recovery rules.

The encrypted Sensitive host fixture passed the combined checks at 384 KiB of Lua arena with both providers and collectors. The 372 and 376 KiB runs encountered allocation rejections. The RAM32 reservation is separate. The standard suite exercises 448 KiB and 1 MiB.
