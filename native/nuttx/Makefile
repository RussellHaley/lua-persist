include $(APPDIR)/Make.defs
PROGNAME = lp
PRIORITY = 100
STACKSIZE = 98304
MODULE = $(CONFIG_LP_PROBE)
CSRCS = sqlite3.c phone_vfs.c tree.c lp_native.c
ifneq ($(wildcard $(APPDIR)/lp/lp_mbed_config.h),)
CSRCS += lz4.c aes.c gcm.c block_cipher.c platform_util.c constant_time.c
CFLAGS += -DLP_FRAMES -DLP_MBED_SIM -DLZ4_MEMORY_USAGE=12 -I$(APPDIR)/lp/include -I$(APPDIR)/lp/library
CFLAGS += -DMBEDTLS_CONFIG_FILE=\"lp_mbed_config.h\"
endif
MAINSRC = lp.c
CFLAGS += -I$(APPDIR)/lp -I$(APPDIR)/interpreters/lua/lua -DPHONE_SQLITE_LEAN=1
CFLAGS += -DSQLITE_CUSTOM_INCLUDE=phone_sqlite_config.h -Os -U__OPTIMIZE__
include $(APPDIR)/Application.mk
