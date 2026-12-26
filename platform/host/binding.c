#include <stddef.h>
/* Standalone host target. Use the installed SQLite default VFS.
 * The historical handset VFS counters are unavailable here. */
#include <sqlite3.h>
unsigned long lp_sql_bytes, lp_sql_syncs;
static int host_open(const char *name, sqlite3 **db, int flags, const char *vfs) {
    (void)vfs;
    return sqlite3_open_v2(name, db, flags, NULL);
}
#define sqlite3_open_v2 host_open
#include "../../native/lp_native.c"
