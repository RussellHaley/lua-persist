#import "style.typ": *
#show: template.with("Lua and native code review",version:"LPS3")
= Findings and release decisions
This review follows request entry, query plans, writer publication, cache reads, allocation, idle movement and offline migration in the SDK. The scope excludes external provider libraries, production handset grants, cryptographic provider internals and board drivers.

== High priority before deployment
- *Service boundary.* `persist/access.lua` exposes allowlisted wrappers to trusted service code. Application code sharing debug, native module loading, raw providers or unrestricted Lua globals could bypass that boundary. Use a service-owned interpreter or equivalent isolation. Never pass application functions as trusted visitors or send results before request completion.
- *Activation.* `persist/generation.lua` binds progress to a caller-supplied generation identifier, source revision and schema. The host must bind that identifier uniquely to the source and destination, quiesce writers and authenticate the activation record. Row revisions and continuations cannot be carried across migration. A whole-volume rollback needs independent host freshness state.
- *Qualification.* Simulated interruption and authenticated reads establish logical ordering. Measure actual barrier behavior, cold-read latency, stack high-water marks and external RAM isolation on each target board before shipping. A busy memory-provider cursor can still build a complete sorted directory between cancellation checks.

== Corrections included
- *Native input contract.* Direct Item operations now check signed lengths before access. Cursor traversal validates depth and offsets against cell boundaries. Sanitized boundary and restart tests are in `spec/tune/api.c`. Valid pointer lifetimes and private cursor ownership remain caller responsibilities.
- Move policy-protected updates behind intent and before-image checks. Authorize row identities on covering indexes and before secondary fetches. Avoid unchecked aggregate and native shortcuts. Suppress denied statistics and revalidate key leases before returning buffered results. Confirmed commits retain their certainty.
- Validate the lengths of compressed metadata before reading additional sectors and check expansion sizes. Verify linked child nonces on idle descent and sibling inspection. Retain both active roots through publication. Legacy migration opens files read-only and rejects tree changes, compaction and commits. Fixed-media tests observed no legacy writes.
- Require a complete source catalog in `persist.upgrade`. Use the verified generation copier and reject a mismatched restart. The final verification still traverses every row in one call. Schedule this offline and allow sufficient time.

== Performance follow-up
The follow-up LPS3 study reduced dispersed read p50 by 20.7% and issued bytes per sequential edit by 5.5%. The remaining questions are target latency, physical write traffic, cursor traversal cost and the impact of memory placement. See `tuning.typ` and `qualification.typ` for the latest measurements and contract tests.
