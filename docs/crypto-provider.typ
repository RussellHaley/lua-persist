#import "style.typ": *
#show: template.with("Mac and NuttX crypto providers", version:"LPS3")

= Same encrypted workload on three paths

The Mac comparison pairs OpenSSL 3.5.10 with the handset’s pinned Mbed TLS sources and four configuration defines. Both providers use the same Mac host build, opaque LuaPersist key interface, disposable key lifetime and benchmark code. The OpenSSL fixture resolves AES-GCM once per process. The Mbed TLS fixture sets the AES key once and uses the configured GCM context. Each arm runs in a fresh process and the first provider alternates across seven pairs.

The NuttX benchmark builds a private copy of the prepared macOS simulator stage. Its benchmark app compiles the handset’s validity check and AES-GCM frame callback verbatim, with the handset’s Mbed TLS build and Darwin entropy provider. The app runs the same Lua workload through that callback. The stage enables large-file support for LPS3. It runs the storage workload without starting the UI or other handset services. The seven simulator trials use fresh boots and disposable hostfs profiles.

Each process seeds 10,000 binary records in groups of 25 into an encrypted LPS3 file with LZ4 and a 32-page cache ceiling. The workload measures 500 dispersed point gets, 100 indexed latest-20 windows, 40 batches of 100 random IDs, and 100 single inserts, updates and deletes. Both environments use the same IDs and data. Read validation occurs outside the timer. The workload checks the persisted values after each mutation phase reopens.

== Latency

Values are microseconds per operation or group. Each cell shows the median trial P50 / P95.

#table(columns: (1.1fr,1.2fr,1.2fr,1.55fr),
  [*Operation*],[*Mac OpenSSL*],[*Mac Mbed TLS*],[*NuttX handset Mbed TLS*],
  [Seed 25],[281.33 / 349.17],[319.63 / 398.92],[981 / 1,239],
  [Single get],[3.42 / 4.25],[10.08 / 11.71],[22 / 27],
  [Latest 20],[8.67 / 16.13],[8.83 / 16.50],[53 / 121],
  [Random batch of 100],[282.71 / 395.71],[883.25 / 1,014.13],[2,035 / 2,457],
  [Create one],[197.79 / 241.58],[242.50 / 292.58],[372 / 449],
  [Update one],[163.25 / 191.63],[200.79 / 233.54],[328 / 393],
  [Delete one],[194.42 / 236.04],[245.58 / 293.17],[378 / 450],
)

On the Mac, Mbed TLS took about 3.1 times as long as OpenSSL for random batches. Latest-20 medians were close on the same host. The simulator includes its NuttX build settings, scheduler, hostfs and handset callback. Its latency measures that complete path on the Mac.

#pagebreak()
= RAM, stack and disk

Each row reports the median of process or trial peaks. Mac RSS and the NuttX allocator high-water mark measure different boundaries. Lua and native counters overlap their enclosing memory metrics.

#table(columns: (1.5fr,1.1fr,1.1fr,1.4fr),
  [*Resource*],[*Mac OpenSSL*],[*Mac Mbed TLS*],[*NuttX handset Mbed TLS*],
  [Process RSS],[7.00 MiB],[5.19 MiB],[—],
  [NuttX heap high-water],[—],[—],[2.97 MiB],
  [Lua memory],[921 KiB peak],[921 KiB peak],[663 KiB sampled],
  [Native allocator peak],[221 KiB],[221 KiB],[222 KiB],
  [Touched stack],[20.70 KiB],[20.70 KiB],[38.96 KiB],
  [Final logical file],[558 KiB],[558 KiB],[559 KiB],
)

Both Mac arms run the workload on a 256 KiB colored pthread stack. The stack watermark includes the Lua engine and provider calls. The handset sample uses NuttX stack coloration and reports the effective task reservation. The median reservation was 191.87 KiB and the highest observed watermark was 42.13 KiB. The NuttX Lua value is the largest sampled live heap for each trial. The Mac runner instruments the Lua allocator throughout the process. The native peak excludes provider storage outside LuaPersist’s allocator.

The final file is the main database’s logical length after the checked close. Both libraries use the same encrypted frame format. Small extent differences can arise as fresh stores are allocated. Neither the operating-system cache nor flash erase behavior is measured by file length. Actual board timing, memory placement and hardware AES performance require qualification with the intended provider and device.

== Reproduce

```sh
make benchmark-crypto-mac
make benchmark-crypto-nuttx
```

The Mac target uses the SDK’s staged Mbed TLS and LZ4 sources. The simulator target needs a prepared handset `build/ce-handset` on macOS and a Python with pexpect. It clones the stage into the SDK build directory. Use the driver’s `--phone` option to point to a different handset checkout and `--stage` to reuse the isolated benchmark binary. Keep builds and timing runs sequential.

The retained timing, memory, stack and disk evidence is in `benchmarks/results/crypto-provider/`. The prior `page-fetch.typ` results describe the host OpenSSL key-file optimization. This study exercises a provider callback in all three configurations.
