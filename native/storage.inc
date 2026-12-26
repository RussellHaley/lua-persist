/* Tree storage boundary. The file adapter owns its handle. Fixed media
 * borrow a partition capability and never truncate, map or open a path. */
typedef struct {
    int fd,mapped,lost;
    const unsigned char *map;
    size_t length;
    LPDevice device;
} Storage;
static int fixed(const Storage *s) { return s->device.sectorBytes!=0; }
static int online(Storage *s) {
    if (fixed(s) && !s->lost && s->device.ready(s->device.context)) s->lost=1;
    return !s->lost;
}
static int storage_size(Storage *s,size_t *bytes) {
    if (fixed(s)) {
        if (!online(s)) return -1;
        *bytes=s->length;
        return 0;
    }
    struct stat st;
    if (fstat(s->fd,&st) || st.st_size<0 || (uint64_t)st.st_size>SIZE_MAX) return -1;
    *bytes=(size_t)st.st_size;
    return 0;
}
static int storage_open(Storage *s,const char *path,int mapped,const LPDevice *d,int frames,unsigned maxUnits,int readonly) {
    if (d) {
        if (mapped || !d->ready || !d->read || !d->write || !d->flush ||
            (d->sectorBytes!=512 && d->sectorBytes!=4096) ||
            (d->erase && d->sectorBytes!=4096) || (frames && d->sectorBytes!=512) ||
            !d->count || d->first>UINT32_MAX-(d->count-1)) return -1;
        uint64_t bytes=(uint64_t)d->count*d->sectorBytes;
        unsigned unit=frames?512:PS;
        if (bytes%unit || bytes<5*unit || bytes>(uint64_t)maxUnits*unit) return -1;
        s->device=*d;
        s->length=(size_t)bytes;
        return online(s)?0:-1;
    }
    if (!path) return -1;
    s->mapped=mapped;
    s->fd=open(path,readonly?O_RDONLY:(O_RDWR|O_CREAT),0600);
    return s->fd<0?-1:0;
}
static int storage_unmap(Storage *s) {
#ifndef __NuttX__
    if (s->map && munmap((void *)s->map,s->length)) return -1;
    s->map=NULL;
#else
    (void)s;
#endif
    return 0;
}
static void storage_remap(Storage *s) {
#ifndef __NuttX__
    if (!s->mapped || storage_unmap(s) || storage_size(s,&s->length) || !s->length) return;
    void *p=mmap(NULL,s->length,PROT_READ,MAP_SHARED,s->fd,0);
    if (p!=MAP_FAILED) s->map=p;
#else
    (void)s;
#endif
}
static int storage_close(Storage *s) {
    int failures=storage_unmap(s)?LP_CLOSE_UNMAP:0;
    if (s->fd>=0 && close(s->fd)) failures|=LP_CLOSE_FD;
    return failures;
}
static int storage_range(Storage *s,size_t off,size_t n) {
    unsigned unit=s->device.sectorBytes;
    return n && off<=s->length && n<=s->length-off && !(off%unit) && !(n%unit) && online(s);
}
static int storage_read(Storage *s,void *buf,size_t n,size_t off) {
    if (fixed(s)) {
        LPDevice *d=&s->device;
        if (!storage_range(s,off,n)) return -1;
        if (d->read(d->context,d->first+off/d->sectorBytes,n/d->sectorBytes,buf)) {
            s->lost=1;
            return -1;
        }
        return 0;
    }
    if (s->map && off<=s->length && n<=s->length-off) {
        memcpy(buf,s->map+off,n);
        return 0;
    }
    return pread(s->fd,buf,n,(off_t)off)==(ssize_t)n?0:-1;
}
static int storage_write(Storage *s,const void *buf,size_t n,size_t off) {
    if (!fixed(s)) return pwrite(s->fd,buf,n,(off_t)off)==(ssize_t)n?0:-1;
    if (!storage_range(s,off,n)) return -1;
    LPDevice *d=&s->device;
    uint32_t sector=d->first+off/d->sectorBytes;
    if ((d->erase && (n!=PS || d->erase(d->context,sector))) ||
        d->write(d->context,sector,n/d->sectorBytes,buf)) {
        s->lost=1;
        return -1;
    }
    return 0;
}
static int storage_sync(Storage *s) {
    if (!fixed(s)) return fsync(s->fd);
    if (!online(s) || s->device.flush(s->device.context)) s->lost=1;
    return s->lost?-1:0;
}
static int storage_created(const char *path) {
    char dir[512];
    if (strlen(path)>=sizeof dir) return -1;
    strcpy(dir,path);
    char *slash=strrchr(dir,'/');
    if (slash) { if (slash==dir) slash[1]=0; else *slash=0; }
    else strcpy(dir,".");
    int fd=open(dir,O_RDONLY|O_DIRECTORY);
    if (fd<0) return -1;
    int rc=fsync(fd);
    close(fd);
    return rc;
}
static int storage_shrink(Storage *s,size_t bytes) {
    if (fixed(s) || storage_unmap(s)) return -1;
    return ftruncate(s->fd,(off_t)bytes);
}
/* Provision only uniformly blank media, never infer blankness from a
 * corrupt descriptor. This explicit operation may scan the whole range. */
static int storage_blank(Storage *s) {
    unsigned char buf[PS];
    int value=-1;
    for (size_t off=0;off<s->length;) {
        size_t n=s->length-off;
        if (n>PS) n=PS;
        if (storage_read(s,buf,n,off)) return 0;
        if (value<0) value=buf[0];
        if (value!=255 && (value!=0 || s->device.erase)) return 0;
        for (size_t i=0;i<n;i++) if (buf[i]!=value) return 0;
        off+=n;
    }
    return 1;
}
