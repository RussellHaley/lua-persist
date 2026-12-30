#import "style.typ": *
#show: template.with("LuaPersist release notes", version: "0.8.0")
= LuaPersist 0.8.0
#note[*Persist Query* (PQuery, or pq) brings multi-collection reads and writes to the collection API. The same handle owns all inputs. No separate query module needs to be imported.]

== What to try first

- Find matching records with `where` and missing relationships with `whereNot`. A filter keeps each outer row once, even if several related records match.
- Return one record per pair with `join`, keep unmatched rows with `leftJoin`, or use `crossJoin` for a product. Chain joins before calling `select`.
- Use `countBy` to count groups, `eachCountBy` to consume them incrementally and `groupBy` when you need every row. Combine scalar sets with `union`, `intersect` and `except`.
- Reuse a query in a bulk write or begin with `updateMany`, `insertMany` or `deleteMany` and finish with `execute()`. Relationship writes are atomic. Insert from a different source collection. A write cannot use its own destination as a related lookup.
- Use LP Tuner to identify missing relationship indexes and compare matched replay costs. Index creation remains an explicit maintenance operation.

== Upgrade from 0.7

Keep the provider, layout, catalog and encryption settings of the existing database. No storage conversion is required for the new queries. The native engine is called *PTree*. Keep using `provider="tree"`.

Install the whole release with `luarocks make lua-persist-0.8.0-1.rockspec` from the source root. Rebuild optional native bindings from the matching checkout. If you copy the SDK into firmware, regenerate its module inventory. The full package contains 40 Lua modules and runtime contains 30. Keep the nested `persist/query/` directory. Internal modules are loaded on demand and their paths have changed.

Use multi-collection operations on trusted Standard handles. Continue using the existing restricted APIs for Private, Sensitive and Secret deployments. Test a copy of a database before making any index changes.

#pagebreak()
= Verify the release

== Correctness

The host matrix exercised the public API, packaging, recovery and planner checks. The local release review reached all 185 registered entry points and passed 226 cases. The manual runner checked 42 examples. Platform qualification included NuttX simulation and Arm cross-build checks.

The release fixes four boundary cases.

+ An ordered ID projection over a compact three-field index can plan and run with no filters.
+ Numeric batch inserts use consistent callback isolation with omitted options and an empty options table.
+ Grouped counts and distinct keys preserve the caller's original index requirement.
+ A custom seek miss outside the requested range stops before charging a visit or fetching a primary record.

== Performance and memory

The final module split was compared with the immediately preceding 0.8 development tree on the same encrypted and compressed fixtures. No persistent slowdown exceeded the review thresholds of 10% at the median or 20% at p95. Smaller p95 increases for `delete20` and `peers20` remain worth watching. The published eight-engine README tables describe the historical 0.7 run.

#note[*Phone qualification remains open.* The focused host check enforced 512 KiB of Lua allocations on both encrypted providers. All 14 checks passed, some at the ceiling. Native allocations and stacks are separate. In the broader sweep, both versions passed 167 of 183 cases per provider. Fifteen 100K music set cases and one 100K telemetry case exceeded the cap. The uncapped, preloaded RAM32 simulator also exceeded 512 KiB. Measure the intended bundle on the physical device.]

Prefer bounded pages or a visitor that releases results. A 4 KiB membership bitmap budget limits only the packed words. A result array, group table or set can still grow with the data.

== Guides

See the #link("api-reference.pdf")[API guide], #link("developer.pdf")[developer guide], #link("tuner.pdf")[LP Tuner guide] and #link("diagrams.pdf")[architecture diagrams]. The repository also includes the runnable PQuery manual in `benchmarks/pquery-suites/manual.md`.
