---
name: luapersist-development
description: Implement an approved LuaPersist roadmap item, run SDK and NuttX qualification, compare matched CRUD benchmarks, and maintain Typst reports and the README. Use for LuaPersist repository work and performance investigations.
---

# Work from the SDK root

Check `git status --short --branch`, `AGENTS.md`, `docs/roadmap.typ` and the applicable sections of `docs/developer.typ` and `docs/requirements.typ`. Inspect `benchmarks/experiments.csv` before repeating an optimization. Preserve existing changes. Stay within the approved item. Never edit another checkout to make this SDK pass.

## Choose the smallest useful loop

1. Run `make doctor`. The portable loop is `make test`. The native loop is `make regression recovery`. The host build downloads pinned source into build if absent. The main workflow uses installed Lua via pkg-config. For a separate sanitizer Lua source set `LUA_SRC` to a tree with onelua.c.
2. Reproduce a bug with a small test in spec. For a performance change capture a clean baseline before changing code. Keep the baseline full CSV and environment together outside the next run directory. Change one factor. Test both success and failure, and reopen when persistent state changes.
3. Run `make verify` for the six host providers, interrupted commit recovery, memory limits and report integrity. Run `make benchmark-quick` for a cheap eight-engine check. Do not publish it.
4. Run `make qualify` for platform changes and release checks. See `platform/qualification.typ` for separate prerequisites and expensive studies. Report missing tools or unrun workloads explicitly. The standalone verify target does not run the simulator. For native or observer changes use `make benchmark-sdk` and inspect `build/benchmarks/sdk/lifecycle.csv`. For platform research use `make research` only after qualification.
5. For a publishable benchmark use a clean SDK revision. If a local commit is authorized, commit tested source separately from its measurements. Otherwise keep the uncommitted measurements exploratory. Never discard other work to obtain clean status.

## Measure and publish

Read `benchmarks/specification.typ`. Use an idle host. Run sequentially, without competing builds. The baseline is encrypted native LPS3 with Mbed TLS, LZ4 and a 32-page adaptive cache. Run the corresponding OpenSSL arm alongside it. Both encrypted arms use AES-256-GCM. Keep SQL and Lua workloads matched. Preserve the original C and Lua ID schedules, queue counts, batch sizes, transaction boundaries, limits and reopen checks. Change the contract version if comparisons would break.

- `make benchmark-full` runs 128 fresh processes. Check both sizes and all eight rotations. A partial file is never evidence of completion. `make benchmark-scale` exercises one million rows with each crypto provider. It is outside the standard totals.
- `make benchmark-compare` checks the current full run against published evidence. Inspect changes flagged for review. Treat 10% as a triage hint. Recheck anomalies on a quiet machine. If compatibility checks fail, explain which input changed. Establish a separate baseline with authorization. Archive the previous evidence and use `make update-readme-new-series` for the approved contract transition. Never mix old and new workloads.
- Review single, latest 20, random 100, getMany, P95, P99 and create, update and delete. Check memory components, RSS and logical disk separately. Include counts and report unsupported metrics. A single bulk observation cannot establish a tail. Summarize effects and costs without guessing causes.
- `make report` renders Typst and PDF in build/reports. With approval, run `make update-readme`, `make report-check`, then inspect `git diff --stat` and the generated tables. Retain environment.json, trials.csv, summary.json and latest.typ. Never commit PDFs or disposable keys. Use Git history to recover an older report.

## Stop conditions and handoff

On failure identify the first failing command, preserve its log under build and run the narrow reproducer. Retry after a specific fix. After two identical failures without new evidence stop that path, finish independent checks and report what remains. Never remove a correctness assertion or reduce a workload to obtain a pass.

Update relevant Typst requirements, design, developer usage and the experiment register. Record adopted and rejected variants, run details and limits. Review `git diff --check`, stage explicit paths and commit only if authorized. Use `make verify-clean` after the intended commits. It tests local HEAD in an isolated temporary clone and checks that the resulting working tree is clean. Report the commit, tests, results, pending risks and next authorized task.
