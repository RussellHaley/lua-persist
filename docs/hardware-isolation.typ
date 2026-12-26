#import "style.typ": note
= Where hardware can help
#note[The U5 owns phone storage. The N6 is independently switched camera and compute hardware. No database migration to the N6 is proposed.]

== STM32U5G9NJH6Q
ST describes about 3 MB of internal SRAM, a Cortex-M33, TrustZone and an MPU. Consult the actual SRAM bank and ECC configuration before reserving a pool. The planned 32 MiB external PSRAM cannot be counted as protected internal capacity. The project's U5 header defines six MPCBB instances.

+ Keep key material and the frame provider behind a secure gateway. Validate handles, buffer range, direction and lifetime on each call. Bind key authority to a profile generation. Invalidate it at lock before waiting for the storage worker.
+ Reserve aligned internal SRAM in the linker map. Use GTZC block-based SRAM protection (MPCBB), security attribution and the MPU to restrict access. Place the database worker in a domain that can access its assigned pool. A nonsecure worker cannot simply dereference secure SRAM. If the worker runs nonsecure, its privileged code remains trusted. Exclude untrusted tasks and bus masters, including DMA and graphics.
+ Account separately for the VM, worker stack, crypto provider, display buffers, system services and camera transfer. Do not spill to external memory on pressure. Reclaim eligible caches first, then return a bounded failure.

== STM32N657
ST lists a Cortex-M55, TrustZone, an MPU, 4.2 MB of contiguous internal SRAM and external memory encryption capabilities. Keep private job buffers in an assigned internal bank. Configure RIFSC and RISAF for the actual SRAM ranges, initiators and compartments. Restrict DMA, image processing and neural acceleration to their specific buffers. Check illegal accesses through the IAC. Restrict debug access on both chips under the product lifecycle policy. Test external encryption for the selected interface separately. It cannot hide data from an authorized bus master.

== What the simulator cannot demonstrate
The study simulator uses `CONFIG_BUILD_FLAT=y`. A C pool limits allocation, with no hardware isolation. A NuttX protected build can separate user and kernel regions. It does not automatically isolate every application sharing one user address space. Confirm the port, linker layout and privilege model before relying on task separation.

#pagebreak()
= Qualification before deployment
#table(columns:(1fr,2.4fr),
[*Test*],[*Required evidence*],
[Placement],[Map all sensitive allocations and high-water stack ranges to internal banks. Verify section bounds at boot, including DMA staging, cache expansion and exhaustion.],
[Isolation],[Use synthetic data on a development board. Confirm the owner can read it while an unauthorized task and unapproved DMA paths cannot. Record fault handling on both chips.],
[Lock],[Stop delivery and hide the UI immediately. Invalidate key authority, complete or reconcile in-flight work and retire all views. Clear native scratch, cached pages, app references, input and rendering buffers. Measure time to last accessible copy.],
[Transitions],[Repeat across suspend, warm reset, watchdog, debug lifecycle changes and N6 power cycling. Check retained banks, DMA completion and cache coherency before handing memory to a different owner.],
[Failure],[Exhaust each pool independently. Require bounded errors, preserved committed state and no external fallback. Test overlapping migration owners and real storage barriers.],
[Performance],[Measure both MCU clocks, worst-case interrupt load, lock latency, stack watermarks, memory contention and energy with display and radio active. Report controller and software costs separately.])

A privileged monitor inside the authorized worker's own domain can still observe live data. For high-value secrets keep operations behind a handle. Avoid sending secret values through generic Lua tables, logs, observers or notifications. A displayable message must still become visible to an authorized renderer. Bound its lifetime there as well.

== References
- #link("https://www.st.com/en/microcontrollers-microprocessors/stm32u5g9nj.html")[ST STM32U5G9NJ specifications] and #link("https://www.st.com/resource/en/reference_manual/rm0456-stm32u5-series-armbased-32bit-mcus-stmicroelectronics.pdf#page=159")[RM0456, SRAM protection and GTZC].
- #link("https://www.st.com/en/microcontrollers-microprocessors/stm32n657x0.html")[ST STM32N657X0 specifications] and #link("https://wiki.st.com/stm32mcu/wiki/Security%3AHow_to_start_with_RIF_on_STM32N6_MCUs")[ST resource isolation guide].
- #link("https://nuttx.apache.org/docs/latest/guides/programs/protected_build.html")[Apache NuttX protected builds] and #link("https://www.lua.org/manual/5.4/manual.html#2.5")[Lua garbage collection].
