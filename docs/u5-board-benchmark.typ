#import "style.typ": *
#show: template.with("U5 AES-GCM board benchmark", version: "LPS3")

= Host preflight

#note[Deferred to the separate board qualification track. The standalone SDK benchmark track uses the existing host providers.]

The STM32U5G9 Cortex-M33 lab adapter and current LuaPersist tree cross-compiled and linked as relocatable Arm objects. The staged workload uses the same Lua source and SDK modules as the simulator crypto comparison. Host preflight artifacts are in `build/u5-board/`, with a source hash manifest, and the relocatable C artifact is `build/seven/arm/lab.o`.

Physical trials recorded here total *zero*. The Mac did not enumerate a U5 debug probe or a board serial endpoint. The lab objects require a board firmware link with an RNG hook, a disposable key issuer, a HAL tick and the target storage and runtime. Identify the board and its debug and serial connections before selecting the firmware configuration. The macOS NuttX Mbed TLS results are available in `crypto-provider.typ` as a separate simulator reference.

== Same-board comparison

Select two frame providers behind the LuaPersist key-reference contract. Use the pinned Mbed TLS software callback as the reference. Adapt the U5G9 fast AES HAL lab path as the hardware provider. Keep the key size, frame nonce and authenticated header, tag handling, LZ4 setting, 32-page cache ceiling, Lua build, storage medium and task stack configuration equal. Use disposable stores on the same target volume. Validate both providers with a known-answer check, wrong-key and modified-frame rejection, and close and reopen in both writer-reader directions before measuring.

Use `benchmarks/crypto_workload.lua` and the staged SDK modules. Each arm seeds 10,000 messages in groups of 25. It times 500 single gets, 100 latest-20 windows, 40 batches of 100 random IDs, and 100 single creates, updates and deletes. Verify the values and reopened store as required by the workload. Run seven pairs in alternating provider order, using a fresh store and synthetic key for each arm.

== Record on the target

+ Identify the board, silicon revision, firmware revision, compiler options, clocks, AES mode and storage medium. Record the timing source and resolution.
+ Capture P50 and P95 latency, operation counts and total phase time. Keep provider initialization and the known-answer check outside the operation timers.
+ Capture RTOS heap high-water, the storage task’s stack high-water and reservation, Lua and native memory, and the hardware provider’s working buffers. Record logical file size after checked close and issued bytes when the storage adapter exposes that counter.
+ Retain the serial trace and raw metrics with the source manifest. A successful HAL compile establishes build compatibility. Board measurements establish latency and memory on that target.
