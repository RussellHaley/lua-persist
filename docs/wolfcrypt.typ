#import "style.typ": *
#show: template.with("NuttX WolfCrypt and hardware AES", version: "LPS3")

= Paired NuttX software comparison

Both arms ran in the same NuttX macOS simulator image, with alternating order across seven pairs and a fresh boot, key and store per arm. Each arm ran the same 10,000-message encrypted LPS3 workload as the earlier handset callback study, including LZ4, a 32-page cache ceiling, 40 batches of 100 random IDs and checked reopen after mutations.

The control compiles the handset’s Mbed TLS callback unchanged. The candidate uses a separate WolfCrypt callback with the same AES-256-GCM frame protocol, buffers and nonce source. This study uses the pinned NuttX recipe’s WolfSSL 5.5.4 release, with an AES-GCM-only configuration and its small-stack setting. Both arms use their software implementations. The shared image includes both libraries. A deployment could link one provider only and would need its own image and memory measurements.

== Latency

Times are microseconds per operation or group. Entries show medians of the trial P50 and P95.

#table(columns: (1.5fr,1fr,1fr),
  [*Operation*],[*Mbed TLS P50 / P95*],[*WolfCrypt P50 / P95*],
  [Seed 25],[956 / 1,217],[965 / 1,192],
  [Single get],[21 / 25],[25 / 28],
  [Latest 20],[52 / 111],[52 / 124],
  [Random batch of 100],[1,908 / 2,216],[2,233 / 2,493],
  [Create one],[356 / 453],[383 / 479],
  [Update one],[312 / 393],[324 / 397],
  [Delete one],[360 / 421],[370 / 432],
)

WolfCrypt’s random-100 P50 was higher in all seven pairs. The median paired increase was 16.5%. The median latest-20 time was equal. Mbed TLS remains the software performance baseline for the handset simulator.

== Memory and disk

Metrics are medians of trial peaks unless noted. Context bytes are the C object sizes outside the tracked LuaPersist allocator. RTOS heap and context sizes describe different boundaries.

#table(columns:(1.5fr,1fr,1fr),
  [*Metric*],[*Mbed TLS*],[*WolfCrypt*],
  [RTOS heap high-water],[3,117,192 B],[3,117,384 B],
  [Native allocator peak],[226,928 B],[226,928 B],
  [Sampled live Lua peak],[678,607 B],[726,744 B],
  [Task stack watermark],[40.4 KiB],[39.0 KiB],
  [Maximum stack watermark],[42.1 KiB],[42.1 KiB],
  [GCM context],[624 B],[320 B],
  [Final logical database],[558.5 KiB],[559.0 KiB],
)

Each task had a 196,456-byte effective stack reservation. The dual-provider image shares the NuttX baseline and static allocation across both arms. The sampled Lua heap depends on garbage collection timing. The final file extent includes page allocation and previous generations. Both providers read files written by the other and rejected wrong keys and tampered data frames using disposable stores.

#pagebreak()
= Hardware AES feasibility

== STM32U5G9

The U5G9 can run the existing AES-256-GCM frame operation on its fast AES engine. Its SAES block can select or wrap device-bound keys and share key material through hardware with the fast AES engine. The U5G9 datasheet assigns GCM to the fast AES block. #link("https://www.st.com/resource/en/datasheet/stm32u5g9nj.pdf#page=77")[ST U5G9 datasheet]

The existing `native/stm32_gcm.c` laboratory adapter uses the ST HAL, normal software-loaded keys, a board RNG hook and a known-answer comparison with Mbed TLS. `scripts/seven-arm.sh` cross-compiled and relocatably linked the U5G9 adapter with the tree, HAL and reference crypto routines. This establishes build compatibility for the lab path. Silicon execution needs the board hooks and peripheral access. The pinned handset NuttX configuration uses the simulator callback for these tests. The pinned U5 chip menu lists U585 and U5A5, and its common legacy STM32 AES driver exposes ECB, CBC and CTR operation paths. #link("https://nuttx.apache.org/docs/latest/guides/chip-specific/stm32_ports.html")[NuttX STM32 port inventory]

== STM32N6

ST documents AES-GCM through CRYP on STM32N655 and STM32N657, including a 256-bit key. N657 also has SAES with protected key features and GCM capability. The current upstream NuttX N6 peripheral inventory has no AES engine entry. Bring-up needs a board-specific HAL, direct-register or reviewed WolfCrypt provider wired to the existing frame interface, with peripheral ownership, clocks and secure-access settings. #link("https://www.st.com/resource/en/datasheet/stm32n657a0.pdf#page=56")[ST N6 datasheet] · #link("https://www.st.com/resource/en/reference_manual/rm0486-stm32n647657xx-armbased-32bit-mcus-stmicroelectronics.pdf")[ST N6 reference manual] · #link("https://nuttx.apache.org/docs/latest/platforms/arm/stm32n6/index.html")[NuttX N6 support]

wolfSSL advertises direct-register hardware support for both families in newer code. That is a candidate for a separate board build with a compatible version. The simulator used the older pinned version and exercised software AES-GCM. #link("https://www.wolfssl.com/bare-metal-stm32-hardware-crypto-with-wolfcrypt-dhuk-and-ccb-device-bound-keys/")[wolfSSL hardware support]

For both boards, qualify the frame provider against software on short, partial and multi-sector frames, including bad tags, reset, timeout and reopen. Measure full fetch latency and memory on actual storage, then isolate peripheral setup and transfer costs. Treat protected key custody as a separate qualification from hardware throughput.

== Reproduction

Obtain WolfSSL v5.5.4-stable at commit `4fbd4fd36a21efd9d1a7e17aba390e91c78693b1` in `build/study/deps/wolfssl-5.5.4`, or point `WOLFSSL_SRC` at that checkout. Run the following from the SDK with a prepared NuttX handset simulator.

```sh
make benchmark-wolfcrypt
bash scripts/seven-arm.sh
```

The paired trial tables, module hashes, interoperability checks and U5 cross-build log are in `benchmarks/results/wolfcrypt/`. The existing Mac and NuttX crypto provider comparison retains its original evidence.
