/* macOS-only, private LMDB object files. Measure allocation size, not VM mappings. */
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/uio.h>
#include <malloc/malloc.h>
extern size_t live_bytes,high_bytes,written;
static inline void *track_add(void *p) {
    if (p) live_bytes+=malloc_size(p);
    if (live_bytes>high_bytes) high_bytes=live_bytes;
    return p;
}
static inline void track_release(void *p) {
    if (p) live_bytes-=malloc_size(p);
    free(p);
}
static inline void *track_resize(void *p,size_t size) {
    size_t before=p?malloc_size(p):0;
    void *q=realloc(p,size);
    if (q) { live_bytes-=before; track_add(q); }
    return q;
}
static inline ssize_t sent(ssize_t n) { if(n>0) written+=n;return n; }
#define malloc(n) track_add(malloc(n))
#define calloc(n,k) track_add(calloc(n,k))
#define strdup(s) track_add(strdup(s))
#define free(p) track_release(p)
#define realloc(p,n) track_resize(p,n)
#define pwrite(f,p,n,o) sent(pwrite(f,p,n,o))
#define writev(f,v,n) sent(writev(f,v,n))
#define pwritev(f,v,n,o) sent(pwritev(f,v,n,o))
