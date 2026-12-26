/* Benchmark the platform dispatch cost with both regions on the host heap. */
#include <stdlib.h>
#include "tree.h"
static void *allocate(void *ctx,LPRegion region,size_t n) {
    (void)ctx; (void)region;
    return malloc(n);
}
static void release(void *ctx,LPRegion region,void *ptr,size_t n) {
    (void)ctx; (void)region; (void)n;
    free(ptr);
}
const LPAllocator *lp_platform_allocator(void) {
    static const LPAllocator host={NULL,allocate,release};
    return &host;
}
