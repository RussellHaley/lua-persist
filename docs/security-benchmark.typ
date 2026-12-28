#import "style.typ": *
#show: template.with("Security-mode benchmark contract", version:"v1")

= Scope and reproduction

#note[These are exploratory host measurements, separate from matched benchmark contract v2. They do not establish handset timings, physical isolation, production Secret provider cost, or a safe PSRAM design.]

Run `make benchmark-security` for seven rotated fresh-process trials of Standard, Private and the inert Secret facade. The target first builds and checks the opaque-key RAM32 probe. Run `make sensitive-profile` for eight fresh-process trials per collector of the current native Sensitive runtime. For development, `python3 benchmarks/security.py --quick` runs one trial, and `python3 scripts/sensitive-runtime.py profile --trials 1` runs one trial per collector through `platform/host/env.sh`.

Evidence is written under `build/benchmarks/security/` and `build/sensitive/runtime-trials.csv` with environment records. The sources were measured on Apple M4 Max with Lua 5.5.1, SQLite 3.55.0 and OpenSSL 3.5.10.

== Standard and Private workload

Each encrypted arm seeds 1,000 binary LPS3 records with LZ4 and an opaque lab key. Setup and final verification are outside operation timings. Standard returns full records for point and batch reads; Private returns its allowlisted projection. The separate projected Standard arm uses a named-field query, so it is not the same implementation path as Private projection.

#table(columns:(1fr,1fr,2.4fr),
[*Operation*],[*Samples*],[*Contract*],
[point],[1,000],[Dispersed point reads; Standard full row, Private projection],
[projected],[1,000],[Standard named-field query and Private projected point read],
[batch100],[100],[100 IDs per operation in input order],
[ordered20],[100],[Twenty indexed rows with the same projected fields],
[insert100 / update100 / delete100],[100 each],[Revision-checked mutations above the seeded ID range],
[deny],[1,000],[Private revoked-grant requests],
[reopen],[20],[Checked close and reopen],
)

Secret uses an inert provider-owned handle. It measures 1,000 verify calls, 1,000 invalid-handle denials and 20 open/retire cycles. It contains no real key provider, database or hardware custody claim.

The encrypted probe emits total, p50, p95 and maximum; p99 is recorded as `-1` because that runner does not emit it. The Secret host runner emits p99. CSV also retains RSS, Lua bytes and logical file bytes.

== Sensitive workload before the 0.4 allocator changes

The native fixture opens a real independent Sensitive state over an encrypted store and measures 1,000 denied reads, 1,000 projected point reads and 100 alternating revision-checked updates. Every update is a real commit. Open and checked retirement are timed separately. Final reopen verifies the original value after the even number of toggling updates.

The profile reserves an explicit 8 MiB host-only arena. This is measurement headroom, not a deployment recommendation. The CSV includes reserved, live, peak, rejected allocation and longest-scan metrics. The current correctness and qualification budgets are documented in `docs/sensitive04.typ`.

== Measured results

For the latest host rerun, see `benchmark-refresh.typ` and the data in `benchmarks/results/refresh/`. The tables below record the original security benchmark results.

Median p50 and p95 are microseconds. RSS and file size are MiB. Bulk phases have limited tail evidence even though point and denial phases have 1,000 samples.

#table(columns:(1fr,1fr,1.2fr,1.2fr,0.8fr,0.8fr),
[*Mode*],[*Operation*],[*p50 us*],[*p95 us*],[*RSS*],[*File*],
[Standard],[point],[2.667],[3.167],[6.531],[0.059],
[Standard],[projected],[10.875],[15.833],[6.531],[0.059],
[Standard],[batch100],[230.125],[310.541],[6.531],[0.059],
[Standard],[ordered20],[44.833],[76.125],[6.531],[0.059],
[Standard],[insert100],[102.125],[144.625],[6.531],[0.059],
[Standard],[update100],[101.708],[121.667],[6.531],[0.059],
[Standard],[delete100],[109.584],[127.875],[6.531],[0.059],
[Standard],[reopen],[197.958],[270.583],[6.531],[0.059],
[Private],[point],[33.417],[51.291],[6.984],[0.059],
[Private],[projected],[32.458],[49.916],[6.984],[0.059],
[Private],[batch100],[441.458],[544.834],[6.984],[0.059],
[Private],[ordered20],[123.375],[202.917],[6.984],[0.059],
[Private],[insert100],[134.416],[201.667],[6.984],[0.059],
[Private],[update100],[169.625],[243.000],[6.984],[0.059],
[Private],[delete100],[171.750],[237.500],[6.984],[0.059],
[Private],[deny],[1.250],[1.708],[6.984],[0.059],
[Private],[reopen],[212.041],[283.166],[6.984],[0.059],
[Secret inert],[invoke],[1.000],[1.417],[2.516],[0],
[Secret inert],[deny],[1.208],[1.667],[2.516],[0],
[Secret inert],[reopen],[3.458],[7.750],[2.516],[0],
)

#table(columns:(0.8fr,1fr,1.2fr,1.2fr,1.1fr,0.8fr),
[*GC*],[*Operation*],[*p50 us*],[*p95 us*],[*Arena peak*],[*File*],
[Incremental],[open],[7542.812],[7542.812],[1.080],[0.029],
[Incremental],[deny],[0.208],[0.250],[1.080],[0.029],
[Incremental],[point],[78.250],[102.001],[1.080],[0.029],
[Incremental],[update100],[179.292],[277.209],[1.080],[0.029],
[Incremental],[close],[2534.438],[2534.438],[1.080],[0.029],
[Generational],[open],[7522.208],[7522.208],[1.061],[0.029],
[Generational],[deny],[0.208],[0.250],[1.061],[0.029],
[Generational],[point],[101.250],[129.292],[1.061],[0.029],
[Generational],[update100],[260.229],[306.542],[1.061],[0.029],
[Generational],[close],[2479.729],[2479.729],[1.061],[0.029],
)

== Interpretation and limits

Private's projected point read is not the same result shape as Standard's full-row point read. Use the separate projected row to understand query and projection costs, and do not describe the full-row ratio as a pure authorization overhead. Secret's inert numbers isolate only facade and policy work.

Before the 0.4 allocator changes, a 1 MiB Sensitive arena did not sustain the 100-update profile. One failing incremental run aborted on iteration 7 with 725,663 live bytes and 42 rejected allocations; another reached iteration 37. Larger 8 MiB arenas completed with the peak values above. Fragmentation and transient growth therefore matter in addition to median live or peak bytes. Do not infer a safe arena size from the peak alone.

Keep the existing Standard v2 benchmark as the regression gate for any shared native, cache, binding or Standard-path change. Do not move the plaintext cache or Sensitive arena to external PSRAM and call that an equivalent security mode. An external cache requires authenticated encryption, freshness, anti-replay, power-loss and bus-master evidence.
