/* Test Lua allocator. Allocate before clearing to preserve realloc failure semantics. */
#include <string.h>
static void *track(void *ud,void *p,size_t old,size_t n) {
    (void)ud;
    size_t prior=p?old:0;
    void *result=n?malloc(n):NULL;
    if (n && !result) return NULL;
    if (live+n>peak) peak=live+n;
    if (p) {
        if (n) memcpy(result,p,n<prior?n:prior);
        volatile unsigned char *b=p;
        for (size_t i=0;i<prior;i++) b[i]=0;
        free(p);
    }
    live=live-prior+n;
    return result;
}
