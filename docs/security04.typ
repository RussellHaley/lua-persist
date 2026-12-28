#import "style.typ": *
#show: template.with("Bulk security", version: "0.4.0")
#let ref(url, label) = link(url, text(fill:accent, weight:"bold")[#label])
#let asvs = "https://github.com/OWASP/ASVS/blob/v5.0.0/5.0/en/"
#let mas = "https://mas.owasp.org/MASVS/controls/"
= What each caller can do

A job ID identifies saved work. It grants no permission to open a store. The trusted host owns authentication, policy, key references and retirement. A caller with a restricted request receives only the operations below.

#table(columns:(1.05fr, 1.82fr, 2.33fr),
  table.header([*Caller*], [*Positive control*], [*Regression that must fail*]),
  [Standard], [Atomic inserts and updates. Automatic and reserved jobs can resume from a committed checkpoint.],
  [After revocation, no further row callback may run. A different source or a store without the job cannot resume it.],
  [Standard with policy], [The original two-argument `insertMany` checks each row. Four authorized inserts must commit.],
  [Denying row three rolls back the batch. Reject option tables and both job forms before invoking callbacks. Hide `updateMany`, writers and job controls.],
  [Private], [Project approved fields. Permit ordered reads and conditional writes under the configured grant.],
  [Both read-only and writable requests must hide bulk callbacks and jobs. Reopen under trusted ownership and check hidden fields, row counts and reserved jobs.],
  [Sensitive], [Read a bounded batch and change an approved field with a matching revision in a dedicated Lua state.],
  [Hide bulk methods, transaction and job controls. Reject extra batch options and hidden writes. Verify the hidden field on reopen and the arena wipe on retirement.],
  [Secret], [Invoke approved typed operations on an opaque handle.],
  [Deny bulk and job operation names and callback arguments before invoking the fixture provider.],
)

== What survives a revoked key
#table(columns:(1.32fr, 1fr, 2.6fr),
  table.header([*Encrypted test*], [*Lock at row*], [*Expected state after reopen*]),
  [Atomic update], [137 of 300], [No changes or revision advance, whether the callback returns a patch or skips the row.],
  [Reserved update], [43 of 300], [40 durable updates. A matching resume changes all 300 values exactly once.],
  [Automatic insert], [27 of 60], [25 rows and the same checkpoint ID. Resume inserts the remaining 35.],
)

#note[Run `make security04` to execute the matrix. Each encrypted lab case uses a fresh process, disposable keys and temporary stores. The runner requires completion markers from both encrypted Private branches on Mbed TLS and OpenSSL.]

#pagebreak()
= Evidence and limits

#ref("https://owasp.org/www-project-application-security-verification-standard/", "OWASP ASVS 5.0.0")
provides the control identifiers below. They identify checks this SDK can support. Application-wide verification also needs host policies, deployment evidence and operational review.

#table(columns:(1.72fr, 3.48fr),
  table.header([*Control*],[*Local evidence and scope*]),
  [#ref(asvs+"0x17-V8-Authorization.md","Authorization") \
   `v5.0.0-8.2.1` through `8.2.3` and `8.3.1`],
  [`spec/sdk/bulk-security04.lua` tests the trusted policy boundary and row denial. `security.lua`, `sensitive-runtime.lua` and `secret.lua` check methods, field projection and typed dispatch.],
  [#ref(asvs+"0x25-V16-Security-Logging-and-Error-Handling.md","Failure handling") \
   `v5.0.0-16.5.1` and `16.5.3`],
  [Policy denials omit statistics and the test marker. Interrupted bulk work rolls back or stops at a durable checkpoint. `retire.lua` checks suppressed delivery and reconciliation. Host logging remains a separate responsibility.],
  [#ref(asvs+"0x24-V15-Secure-Coding-and-Architecture.md","Dependencies") \
   `v5.0.0-15.1.2`],
  [`scripts/sbom04.py` records resolved versions, source pins, licenses, hashes and dependencies. Review supplier maintenance and advisories separately.],
  [#ref(mas+"MASVS-STORAGE-1/","MASVS-STORAGE-1") \
   #ref(mas+"MASVS-STORAGE-2/","MASVS-STORAGE-2")],
  [The bulk fixture checks a synthetic marker in the live pool, after revocation and in closed store files. `spec/ram32/lifetime.lua` shows an already delivered Lua value survives native clearing. The host must clear its own copies.],
)

== Reproduce the checks
`make verify` runs the matrix, six host providers, recovery tests and the inventory check.
`spec/sdk/spill04-encrypted.lua` exercises rollback and commit after encrypted spill on both host builds. Sensitive runs both isolated and combined sessions. Both collectors must reach delivery revocation after conditional writes with and without deliberate allocation failure. See `sensitive04.typ` for the memory sweep.

== Read the inventory
`make sbom` writes the current release inventory to `build/lua-persist-0.5.0.cdx.json`. The matrix above records the 0.4 bulk contract retained by 0.5.
The #ref("https://cyclonedx.org/docs/1.6/json/", "CycloneDX 1.6") build inventory separates the portable SDK from six optional host modules. The rockspec and Lua files have individual hashes. The host entries record selected binaries and build inputs. macOS also records direct non-system libraries. The inventory excludes firmware, system libraries, development tools, documentation and benchmark programs.

Run `make sbom-check` against an existing build. For offline schema validation, supply Python with `jsonschema` and `referencing` and put `bom-1.6.schema.json`, `spdx.schema.json` and `jsf-0.82.schema.json` from the #ref("https://github.com/CycloneDX/specification/tree/1.6/schema","1.6 schema directory") in one folder.

```sh
source platform/host/env.sh
python3 -B scripts/sbom04.py --check --schema-dir "$SCHEMA_DIR"
```
