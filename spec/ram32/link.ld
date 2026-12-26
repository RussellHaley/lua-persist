/* Synthetic link-only range. Replace with the reserved board memory region. */
MEMORY { LP_SRAM (rw) : ORIGIN = 0x20000000, LENGTH = 384K }
SECTIONS {
    .lp_internal (NOLOAD) : ALIGN(512) {
        KEEP(*(.lp_internal))
    } > LP_SRAM
    __lp_sram_start = ORIGIN(LP_SRAM);
    __lp_sram_end = ORIGIN(LP_SRAM) + LENGTH(LP_SRAM);
}
