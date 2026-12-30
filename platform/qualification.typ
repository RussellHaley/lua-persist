#import "../docs/style.typ": *
#show: template.with("Qualification runbook",version:"LPS3")
= Choose a test boundary
#note[*Regular development.* Run `make doctor`, `make verify` and `make benchmark-quick`. No phone tree is required. The standalone C binding uses the default host SQLite VFS. Metered VFS bytes and sync counts require the separate instrumentation build.]

== Standalone checkout
Select the desired Lua through PATH and PKG_CONFIG_PATH. Both must identify the same ABI. Lua 5.5 uses the seeded form of lua_newstate. The host runner supplies its allocation tracker through this API. It requires no fork of Lua. Make host pins LMDB, LZ4 and Mbed TLS under build. For disconnected runs, prepopulate `build/lmdb`, `build/study/deps/lz4` and `build/study/deps/mbedtls` with clean Git clones at the commits in `platform/host/build.sh`. Keep these directories outside Git.

The native regression target stages private modules to avoid accidentally testing another build. The recovery target tests abrupt exits before and after root publication, a damaged root, replay and the encrypted pool limit. The report check validates all trial counts, ordering, statistics, checksum and generated files. A quick run is suitable for smoke testing. Full runs take several minutes. Run the million-row encrypted benchmark separately for both providers with `make benchmark-scale`. Use Mbed TLS as the AES-GCM baseline and retain OpenSSL in the same comparisons. The compact unencrypted formats have lower storage limits.

== LuaPersist 0.8.0 checks

Use `make conformance` for entry-point coverage. Run `make benchmark-pquery-manual PQUERY_BUNDLE=/path/to/pquery-suite` to check the examples against the saved SDKs and stores. For the large-result memory checks use the same bundle and the separate diversity fixtures.

```sh
make check-pquery-memory PQUERY_BUNDLE=/path/to/pquery-suite \
  DIVERSITY_FIXTURES=/path/to/suite4/fixtures
```

These checks enforce 512 KiB of Lua allocations on the host. Include native pool, cryptography, stack and application memory separately in a device budget. See `benchmarks/pquery-suites/README.md` for the four performance suites and their fixture requirements.

== GitHub CI

The macOS workflow runs the existing SDK tests, recovery checks and Typst/report verification through `make verify`. It also runs the small eight-engine workload as a correctness smoke check. Its timing samples are excluded from published comparisons. The workflow uses read-only repository permissions. Handset and board qualification use their separate environments.

== Platform release checks
Run `make qualify` from a clean disposable checkout with the handset source available through PHONE_ROOT (default under the user's home at feature-phone/software). The current scripts expect the project's macOS tools, Homebrew, an Arm bare-metal toolchain, Bash, patches, simulator build prerequisites, Git archives of apps and NuttX, the cached Lua tarball and a built Lua simulator. Configure PYTHON or LP_PYTHON with pexpect, NUTTX_SIM for the binary and LUA_SRC for the sanitizer source tree. Allow at least 10 GiB free and pinned dependency downloads.

Keep the local Git history through `dfad40713219e0483ed21a7c7912c13e0d92c618`. The historical migration and handoff patches apply to that revision. All five handoff digests must match. The migration destination, crash recovery and RAM32 cache tests run the candidate code. For cross-version checks, `make rc5-roundtrip` also needs `v0.3.0rc5`. It tests both directions on shared records, indexes and journal entries. It does not qualify older software to resume new job metadata or streaming rules.

The platform target runs the former verify workflow, 32-bit Lua, compatibility, RC3, cache, storage, sanitizer, fault, migration, revocation, large-volume and bounded simulator checks. The dense test needs at least 6 GiB free on its temporary file system. Watch the first failing command. Keep the failing log and rerun only that stage after fixing the cause. No deployment or handset activation is part of the suite.

#pagebreak()
= Additional research
The current optional `make research` target runs after qualification. It measures legacy SDK compatibility and 100,000-row windows, checked shutdown, cache hardening and workload locality. The separate scripts in `benchmarks/experiments.csv` identify older studies. Their output and dependencies reflect their original source revisions. Never overwrite current tables with a historical replay. Work in a disposable copy for a replay, since older targets can regenerate documents in place.

== Evidence map
- `benchmarks/results/latest/` contains the published 0.7 host data, summarized statistics and environment. Run `make report` with no local full data to rebuild the published report. Use `make report-check` to check it even if local data exists.
- `benchmarks/results/matched32-v1/` contains the original eleven-phase inputs, source and measured rows. Compile report.typ in that directory. Its historical launcher expects a specific temporary build path. Use the current runner for new measurements.
- `benchmarks/results/matched-v2/` contains the previous seven-engine evidence and its original OpenSSL baseline. The matching report and specification sit under `benchmarks/`.
- `benchmarks/results/history/` contains legacy trial tables and selected historical analysis scripts. Pilots are exploratory. Original path fragments are retained for provenance. The archive includes the OpenSSL and Mbed TLS comparison, 32-page studies and prior SQL baselines.
- `spec/history/inputs.json` maps frozen Lua modules to SHA-256 checksums. These files replace patching old changes into a continuously evolving working directory. Historical tests use the current native bindings. Old binaries and system libraries are outside that comparison.

== Publication procedure
Record a clean local revision before running the full suite. Use `make benchmark-compare` before replacing a published result. Review runtime, CPU, build inputs and tool versions. When methods differ, open a separate comparison series. A corrected reporting script can be checked against saved raw data. Do not claim a historical platform test was rerun merely because a report compiled.

Keep compiled reports, keys, binary dependencies and temporary profiles under ignored build paths. Report board support only after testing access isolation, real storage flush barriers and reset behavior on the device.
#pagebreak()
= Local handover evidence
#note[Host measurements on the Apple M4 Max using Lua 5.5.1. These data describe this handover. The generated README and latest.typ track subsequent full runs independently.]

Two complete version 2 host runs each produced 98 trial processes and 2,940 phase rows. The initial series overlapped platform qualification. The repeat used an otherwise idle SDK checkout at `ae24745`. No native, Lua runtime or workload source changed between them. The initial series remains available from the Git history of `benchmarks/results/latest`. In the 100,000-message runs the median encrypted random read changed from 3.375 to 3.417 µs. Direct SQL varied more, from 4.041 to 5.583 µs. Do not infer a stable platform advantage. The SQL batch of 100 took 108.42 and 106.33 µs. The encrypted SDK batch took 377.42 and 382.58 µs.

== Separate capacity and lifecycle checks
The one-million-message run completed all 30 phases on the encrypted host and closed at 63,155,712 bytes. It used a native peak of 248,912 bytes, process RSS of 7,946,240 bytes and a Lua peak of 1,071,286 bytes. Repetitive synthetic messages compress well. The independent dense simulator fixture grew to 2,709,586,432 bytes for 1,500,120 rows. The simulated worker updated and reopened it, then the host verified it.

The separate SDK lifecycle suite recorded seven trials, each with 15 phases. Median single reads after a native purge took 4.791 µs versus 0.917 µs warm. In the 1,000-row fixture, deleting 900 rows left 82,944 bytes before compaction and 34,816 bytes after. The policy fixture denied expired requests. This exercise cannot demonstrate physical RAM isolation.

See `benchmarks/results/qualification/million.txt` and `lifecycle.csv` in that directory. These fixtures are independent of the release comparison and remain fixed until explicitly refreshed. The release checks covered the six providers, Lua 32-bit values, sanitizer and crash tests, RC3 scenarios, transfer from historical layouts, checked shutdown, corrupted metadata, pool cleanup and the native and bounded NuttX simulators. Historical experimental code is preserved for investigation. Rebuilding the historical documents does not rerun every superseded implementation.

== Historical SQLite fixture

If any of the SQLite amalgamation, prototype VFS, configuration or lock
patch files are missing, `make qualify` stages all five files together
from handset commit `b5341b3cba304b86e4c7b8b8cbd310b74ee39f81`. The
commit and blobs must be present in the local Git repository at
`PHONE_ROOT`. A complete working fixture takes precedence. The fallback
uses a temporary directory in the SDK build tree and removes it on exit.
It leaves the phone checkout, firmware inputs and release pins untouched.
Normal standalone host tests use the installed SQLite library.
