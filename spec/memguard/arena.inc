/* Host-only single owner model. Static allocation confers no access control. */
#include <assert.h>
#include <stdio.h>
#ifndef GROUPS
#define GROUPS 0
#endif
enum { SLOT=5*1024, DIRTY_SLOTS=48-14*GROUPS, POOL=384*1024 };
_Static_assert(136+5*DIRTY_SLOTS+68*GROUPS<=384,"arena overflow");
static _Alignas(32) unsigned char pool[POOL];
static size_t occupied[3+DIRTY_SLOTS+GROUPS];
static unsigned peak_slots,denials;
static size_t slot_offset(unsigned i) {
    if (!i) return 0;
    if (i==1) return 112*1024;
    if (i==2) return 128*1024;
    if (i>=3+DIRTY_SLOTS)
        return 136*1024+DIRTY_SLOTS*SLOT+(i-3-DIRTY_SLOTS)*68*1024;
    return 136*1024+(i-3)*SLOT;
}
static void *arena_take(void *ctx,LPRegion region,size_t bytes) {
    (void)ctx;
    unsigned start=0,end=1;
    if (region==LP_CACHE) { start=3+DIRTY_SLOTS; end=start+GROUPS; }
    if (region==LP_TRANSFORM) { start=1; end=3; }
    if (region==LP_DIRTY) { start=3; end=3+DIRTY_SLOTS; }
    for (unsigned i=start;i<end;i++) {
        if (occupied[i] || bytes>slot_offset(i+1)-slot_offset(i)) continue;
        occupied[i]=bytes;
        if (region==LP_DIRTY && i-2>peak_slots) peak_slots=i-2;
        return pool+slot_offset(i);
    }
    denials++;
    return NULL;
}
static void arena_return(void *ctx,LPRegion region,void *ptr,size_t bytes) {
    (void)ctx; (void)region;
    for (unsigned i=0;i<3+DIRTY_SLOTS+GROUPS;i++) {
        if (pool+slot_offset(i)!=ptr) continue;
        assert(occupied[i]==bytes);
#ifdef PROBE
        for (size_t j=0;j<bytes;j++) assert(!pool[slot_offset(i)+j]);
#endif
        occupied[i]=0;
        return;
    }
    abort();
}
const LPAllocator *lp_platform_allocator(void) {
    static const LPAllocator a={NULL,arena_take,arena_return};
    return &a;
}
static inline __attribute__((unused)) void scrub_frames(Tree *t) {
    Frames *f=t->frames;
    if (!f) return;
    wipe(f->plain,sizeof f->plain);
    wipe(f->scratch,sizeof f->scratch);
    wipe(f->wire,sizeof f->wire);
    if (f->lz) wipe(f->lz,LZ4_sizeofState());
}
#ifdef PROBE
int guard_counts(int slot) {
    int count=0;
    size_t begin=slot==0?0:slot_offset(1),end=slot==0?slot_offset(1):POOL;
    for (size_t i=begin;i+16<=end;i++) if (!memcmp(pool+i,"unique-TEST-1234",16)) count++;
    return count;
}
#endif
__attribute__((destructor)) static void report_arena(void) {
    for (unsigned i=0;i<3+DIRTY_SLOTS+GROUPS;i++) assert(!occupied[i]);
    printf("ARENA,%u,%u\n",peak_slots,denials);
}
