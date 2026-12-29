/* Single-threaded measurement only. Wrap the default VFS in this disposable
 * process. Keep all file methods except xWrite/xSync/xClose unchanged. */
#include <stddef.h>
static sqlite3_vfs *underlying;
static sqlite3_vfs measured;
static struct file_meter {
    sqlite3_file *file;
    const sqlite3_io_methods *base;
    sqlite3_io_methods methods;
    int journal;
} meters[8];
static uint64_t main_bytes, journal_bytes, sync_calls;

static struct file_meter *meter(sqlite3_file *f) {
    for (unsigned i=0;i<8;i++) if (meters[i].file==f) return &meters[i];
    abort();
}
static int trace_write(sqlite3_file *f,const void *buf,int n,sqlite3_int64 off) {
    struct file_meter *m=meter(f);
    int rc=m->base->xWrite(f,buf,n,off);
    if (rc==SQLITE_OK) {
        if (m->journal) journal_bytes+=n;
        else main_bytes+=n;
    }
    return rc;
}
static int trace_sync(sqlite3_file *f,int flags) {
    int rc=meter(f)->base->xSync(f,flags);
    if (rc==SQLITE_OK) sync_calls++;
    return rc;
}
static int trace_close(sqlite3_file *f) {
    struct file_meter *m=meter(f);
    f->pMethods=m->base;
    m->file=NULL;
    return f->pMethods->xClose(f);
}
static int trace_open(sqlite3_vfs *vfs,const char *name,sqlite3_file *f,int flags,int *out) {
    (void)vfs;
    int rc=underlying->xOpen(underlying,name,f,flags,out);
    if (rc!=SQLITE_OK || !(flags&(SQLITE_OPEN_MAIN_DB|SQLITE_OPEN_MAIN_JOURNAL))) return rc;
    struct file_meter *m=meter(NULL);
    m->file=f;
    m->journal=!!(flags&SQLITE_OPEN_MAIN_JOURNAL);
    m->base=f->pMethods;
    int version=m->base->iVersion;
    assert(version>=1 && version<=3);
    size_t len=version==1?offsetof(sqlite3_io_methods,xShmMap):
        version==2?offsetof(sqlite3_io_methods,xFetch):sizeof m->methods;
    memcpy(&m->methods,m->base,len);
    m->methods.xWrite=trace_write;
    m->methods.xSync=trace_sync;
    m->methods.xClose=trace_close;
    f->pMethods=&m->methods;
    return rc;
}
static void install_meter(void) {
    underlying=sqlite3_vfs_find(NULL);
    assert(underlying);
    measured=*underlying;
    measured.zName="lp-traffic";
    measured.pNext=NULL;
    measured.xOpen=trace_open;
    assert(sqlite3_vfs_register(&measured,1)==SQLITE_OK);
}
static void traffic(const char *name) {
    if (!underlying) return;
    if (name) printf("TRAFFIC,%s,%llu,%llu,,,,,,,,,,%llu,%llu,,,\n",name,
        (unsigned long long)(main_bytes+journal_bytes),(unsigned long long)sync_calls,
        (unsigned long long)main_bytes,(unsigned long long)journal_bytes);
    main_bytes=journal_bytes=sync_calls=0;
}
