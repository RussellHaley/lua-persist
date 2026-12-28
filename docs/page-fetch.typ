#import "style.typ": *
#show: template.with("Encrypted page fetch", version: "LPS3")

= Resolve the OpenSSL cipher once per owner

The OpenSSL 3 key-file path now resolves AES-256-GCM when the tree opens. The owner releases the fetched provider implementation at close. Each frame still gets its own cipher context, with the existing key, nonce, authenticated header, tag verification and failure wiping. The change follows OpenSSL’s guidance for repeated use of an algorithm. #link("https://docs.openssl.org/3.5/man7/ossl-guide-migration/")[OpenSSL migration guide]

This study measured the macOS OpenSSL key-file adapter. Opaque key references, the Mbed TLS simulator and the STM32 adapter resolve encryption through their own paths. The storage format continues to use the same AES-GCM frames and LZ4 data.

== Paired encrypted LPS3 results

Each arm invoked the SDK’s `getMany` on the same encrypted LPS3 file with LZ4 and the 32-page RAM32 pool. There were 12 alternating pairs at each size, with 40 batches of 100 deterministic random keys per process. Both arms checked every returned row. A control study used identical modules on both sides. Host timing variation is visible in the raw trials.

#table(columns: 6,
  [*Rows*],[*P50 before µs*],[*P50 after µs*],[*P95 before µs*],[*P95 after µs*],[*Paired P50 change*],
  [10,000],[248.35],[242.06],[357.21],[349.96],[-1.7%],
  [100,000],[275.33],[262.29],[390.98],[377.81],[-4.4%],
)

Latency columns are medians of trial percentiles. The paired change is the median per-pair percentage. At 100,000 rows all 12 pairs improved at P50. The counts of page loads, cache hits and evictions matched between arms.

#table(columns: 5,
  [*Rows*],[*Peak RSS MiB before / after*],[*Peak Lua MiB before / after*],[*Native read peak bytes before / after*],[*Logical file size both*],
  [10,000],[7.008 / 7.031],[1.288 / 1.288],[187,104 / 187,112],[562,176 B],
  [100,000],[7.047 / 7.047],[1.328 / 1.329],[187,104 / 187,112],[5,212,160 B],
)

The native allocator counter includes the extra owner pointer. The OpenSSL provider’s separate allocations are reflected in process RSS and are outside the native counter. The logical file size measures the shared fixture. The workload exercises host POSIX reads with the OS cache and produces no board or physical media timing.

== Page initialization experiment

The second experiment zeroed only the unused tail of each decoded page. It preserved the output checksum and the failure wipe. Paired P50 improved by 1.7% at 10,000 and 0.5% at 100,000. Only six of the twelve 100,000-row pairs improved. Native peak memory and logical disk length matched the control. The SDK keeps the existing page initialization. The patch and trial evidence are archived for reproducibility.

== Verification and reproduction

The host recovery suite includes correct-key reopen and rejection of a wrong key and modified encrypted data. The fixture reads after cache purges so it exercises authentication on cache misses. The standard regression and lifecycle checks exercise commit, reopen and cache handling. Both modules reopened and read a store written by the other.

Build the reference module at `8d36deb` with `make host`, and use its `build/host/pool/lp_native.so` as the reference. Build the candidate with the same command. Run the following from the candidate checkout. Each module must be in a separate file.

```sh
python3 benchmarks/read_profile.py getmany \
  --reference-native path/to/reference/lp_native.so \
  --trials 12 --output build/benchmarks/page-fetch/repeat
```

The raw trials, build details and rejected patch are in `benchmarks/results/page-fetch/`. This focused benchmark leaves the seven-engine contract’s workload and published tables intact.
