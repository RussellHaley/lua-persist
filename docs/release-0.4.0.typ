#import "style.typ": *
#show: template.with("Release notes", version: "0.4.0")

= LuaPersist 0.4.0

This release stabilizes the 0.4 public Lua API on Lua 5.4 and 5.5. It carries forward the implementation and platform checks from `v0.4.0rc1`.

== New in 0.4

- Atomic bulk inserts and updates, including support for large transactions on eligible providers.
- Opt-in progressive bulk jobs with durable checkpoints, status queries, resumption, and abandonment.
- Bounded change tracking, durable streamed reactions, and draft saves inside transactions.
- Native spilling with configurable dirty-page budgets on supported storage configurations.
- A smaller Sensitive runtime arena footprint and coverage of encrypted Private integration.

Read the #link("https://github.com/WinLua/lua-persist/blob/v0.4.0/docs/api-reference.typ")[API reference], #link("https://github.com/WinLua/lua-persist/blob/v0.4.0/docs/transactions04.typ")[bulk guide], and #link("https://github.com/WinLua/lua-persist/blob/v0.4.0/docs/security04.typ")[security profile matrix]. Download the release archive and host CycloneDX SBOM from #link("https://github.com/WinLua/lua-persist/releases/tag/v0.4.0")[GitHub Releases].

== Upgrade from 0.3 RC5

+ Back up the data and drain pending durable reactions before changing versions.
+ Install `lua-persist-0.4.0-1.rockspec` from the `v0.4.0` checkout. Rebuild the native modules and C integrations from the same tag. Sensitive C structures changed.
+ Open shared stores with their existing schemas and provider settings. The RC5 round-trip checks cover classic and binary layouts, five persistent providers, encrypted OpenSSL and Mbed TLS stores, and legacy reaction journals.
+ Restore the backup for a rollback to RC5 after using progressive jobs or streamed reactions. Those features introduce state that RC5 cannot manage.

To preserve RC5 transaction limits, set `notifications = {maxChanges=256, maxWrites=256}`. A file-backed write can spill unpublished pages before commit. Rollback preserves data visibility while storage traffic can still occur. Measure physical wear with the target device and its controller.

== Verification and deployment

Run `make verify-clean` for standalone host checks and `make rc5-roundtrip` for compatibility with the RC5 tag. Platform evidence includes 32-bit Lua, NuttX, RAM32, simulated flash, and a 1.5-million-record encrypted simulator store. Test physical storage barriers, power loss, memory placement, and latency on the intended hardware before deployment. Restricted requests still limit the mutations they expose, including the handset's open requirement for authorized atomic linked Private writes.
