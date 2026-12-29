/* Single owner copy-on-write B+ tree. All on-disk integers are little endian.
 * Leaves and branches use sorted length-prefixed pairs. A branch stores a
 * lower bound and child page number. Boundaries survive empty child leaves.
 */
#include "tree.h"
#if defined(__aarch64__) && defined(__ARM_FEATURE_CRC32) && defined(__AARCH64EL__) && !defined(LP_PORTABLE_CRC)
#include <arm_acle.h>
#define LP_ARM_CRC 1
#endif
#ifdef LP_FRAMES
#include <lz4.h>
#if defined(LP_MBED_SIM) || defined(LP_HOST_MBED)
#include <mbedtls/gcm.h>
#endif
#ifdef LP_HOST_TRANSFORMS
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <zstd.h>
#endif
#endif
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#if !defined(__NuttX__) && (defined(__APPLE__) || defined(__linux__) || defined(__FreeBSD__))
#include <sys/statvfs.h>
#define LP_STATVFS 1
#endif
#ifndef __NuttX__
#include <sys/mman.h>
#endif

enum { PS=4096, HEAD=12, MAXP=32768, HEIGHT=10 };
#ifdef LP_INTERNAL_RAM32
#if !defined(LP_FRAMES) || defined(LP_PLATFORM_ALLOCATOR)
#error "LP_INTERNAL_RAM32 requires LP_FRAMES and owns the allocator"
#endif
enum { MAXDIRTY=34, MAX_CACHE=32 };
#else
enum { MAXDIRTY=128, MAX_CACHE=2048 };
#endif
enum { VIRTUAL=0x40000000, REGION=32768, REGIONS=192, LARGE_MAX=REGION*REGIONS };
enum { LARGE_EXTENTS=3*MAXDIRTY };
/* The wide allocator shares storage with the classic sector map. Use
 * the remainder for short key-only edits, including the drain scratch
 * row. No extra heap, stack-sized Item or plaintext temporary file. */
enum { KEY_BATCH=384 };
typedef struct { unsigned char key[19]; signed char length; } KeyEdit;
typedef struct {
    Item row;
    KeyEdit changes[KEY_BATCH];
    uint16_t order[KEY_BATCH];
    unsigned count;
    int failed;
} KeyBatch;
typedef struct {
    unsigned char dir[3][PS],map[PS],other[PS];
    /* Allocations grow from the front and retirements grow from the back. */
    unsigned extents[LARGE_EXTENTS];
    unsigned start,loaded,count,removedCount;
    uint32_t baseRewrites;
    int reverse;
    KeyBatch batch;
} Large;
_Static_assert(sizeof(Large)<=MAXP,"allocation workspace");
typedef struct { unsigned char b[PS]; unsigned char nonce[12],units; } Page;
typedef struct { unsigned id,old; Page p; uint16_t hint; } Dirty;
#include "storage.inc"
enum { GROUP=16, BUCKETS=256 };
typedef struct {
    Page page;
    unsigned tag;
    uint16_t offsets[64],next;
    unsigned char steps,recent;
} Slot;
typedef struct { Slot slots[GROUP]; } Block;
struct Tree {
    LPAllocator allocator;
    const char *cause;
    int denied;
    Storage io;
    int dead,begun;
    struct Frames *frames;
    int sealed;
    unsigned root,work,seq,hint,nd,limit,threshold,trims,trimErrors;
    unsigned dirtyLimit,spillCount,dirtyBase,spareCount;
    /* Cell position from the last forward seek on a staged leaf. */
    unsigned seekPage;
    uint16_t seekOffset;
#ifdef LP_FRAMES
    uint16_t dirtyAge[MAXDIRTY],dirtyClock;
    unsigned char spillDepth,seekDepth;
#endif
    Dirty *spare;
    unsigned idlePos[HEIGHT+1],idleSeq,idleStarted,idleSweep,idleFinish,idleDone,idleHigh;
    unsigned merge,nr,merges,pendingMerges;
    unsigned retired[MAXDIRTY];
    int wide,legacy;
    union { Large large; unsigned char state[MAXP]; }; /* free, live, previous, staging */
    Dirty *dirty[MAXDIRTY];
    Block base,*blocks[MAX_CACHE/GROUP];
    uint16_t buckets[BUCKETS]; /* links use slot + 1 */
    unsigned hand,pages,ceiling,requests,misses,quiet;
    Metrics stats;
#ifndef LP_ARM_CRC
    uint32_t crc[4][256];
#endif
};
static void *reserve(const LPAllocator *a,LPRegion region,size_t bytes) {
    if (!a || !a->allocate) return calloc(1,bytes);
    void *p=a->allocate(a->context,region,bytes);
    if (p) memset(p,0,bytes);
    return p;
}
static void release(const LPAllocator *a,LPRegion region,void *p,size_t bytes) {
    if (a->release) a->release(a->context,region,p,bytes);
    else free(p);
}
static void *tree_alloc(Tree *t,LPRegion region,size_t bytes) {
    void *p=reserve(&t->allocator,region,bytes);
    if (p) {
        t->stats.nativeBytes+=bytes;
        if (t->stats.nativeBytes>t->stats.nativePeak) t->stats.nativePeak=t->stats.nativeBytes;
    }
    return p;
}
/* Load the eraser through a volatile function pointer so the call
 * survives dead-store elimination, including for released slots. */
static void wipe(void *ptr,size_t n) {
    static void *(*volatile erase)(void *,int,size_t)=memset;
    erase(ptr,0,n);
}
static void tree_free(Tree *t,LPRegion region,void *p,size_t bytes) {
#ifdef LP_FRAMES
    if (region==LP_DIRTY && t->sealed) wipe(p,bytes);
#endif
    t->stats.nativeBytes-=bytes;
    release(&t->allocator,region,p,bytes);
}
static unsigned get16(const unsigned char *p) { return p[0]+256u*p[1]; }
static void put16(unsigned char *p,unsigned n) { p[0]=n; p[1]=n>>8; }
static unsigned get32(const unsigned char *p) { return get16(p)|(get16(p+2)<<16); }
static void put32(unsigned char *p,unsigned n) { put16(p,n); put16(p+2,n>>16); }
static uint32_t sum(Tree *t,const unsigned char *p) {
    uint32_t s=~0u;
#ifdef LP_ARM_CRC
    (void)t;
    s=__crc32w(s,get32(p+4));
    for (int i=8;i<PS;i+=8) {
        uint64_t word;
        memcpy(&word,p+i,sizeof word);
        s=__crc32d(s,word);
    }
#else
    for (int i=4;i<PS;i+=4) {
        s^=get32(p+i);
        s=t->crc[3][s&255]^t->crc[2][(s>>8)&255]^t->crc[1][(s>>16)&255]^t->crc[0][s>>24];
    }
#endif
    return ~s;
}
static int cmp(const unsigned char *a,int an,const unsigned char *b,int bn) {
    int d=memcmp(a,b,an<bn?an:bn);
    return d?d:an-bn;
}
static int size(const unsigned char *p) { return 4+get16(p)+get16(p+2); }
static int end(const Page *p) { return get16(p->b+4); }
static int branch(const Page *p) { return p->b[6]; }
static Slot *entry(Tree *t,unsigned i) {
    return &t->blocks[i/GROUP]->slots[i%GROUP];
}
static Slot *invalidate(Tree *t,unsigned id) {
    uint16_t *link=&t->buckets[id%BUCKETS];
    while (*link) {
        Slot *s=entry(t,*link-1);
        if (s->tag==id+1) {
            *link=s->next;
            s->tag=s->recent=0;
            return s;
        }
        link=&s->next;
    }
    return NULL;
}
#ifdef LP_FRAMES
static void discard_cached_frame(Tree *t,unsigned id) {
    Slot *slot=invalidate(t,id);
    if (slot && t->sealed) wipe(&slot->page,sizeof slot->page);
}
#endif
static void clear_block(Block *b) {
    wipe(b,sizeof *b);
}
static void drop_block(Tree *t) {
    unsigned first=t->pages-GROUP;
    Block *b=t->blocks[first/GROUP];
    for (unsigned i=0;i<GROUP;i++)
        if (b->slots[i].tag) invalidate(t,b->slots[i].tag-1);
    clear_block(b);
    tree_free(t,LP_CACHE,b,sizeof *b);
    t->blocks[first/GROUP]=NULL;
    t->pages=first;
    if (t->hand>=first) t->hand=0;
}
int tree_cache_limit(Tree *t,unsigned pages) {
    if (!t || pages<GROUP || pages>MAX_CACHE || pages%GROUP) return -1;
    while (t->pages>pages) drop_block(t);
    t->ceiling=pages;
    t->requests=t->misses=t->quiet=0;
    return 0;
}
#ifdef LP_FRAMES
static void clear_workspace(Tree *);
#endif
void tree_cache_purge(Tree *t) {
    if (!t) return;
    t->seekPage=0;
#ifdef LP_FRAMES
    clear_workspace(t);
#endif
    while (t->pages>GROUP) drop_block(t);
    clear_block(&t->base);
    memset(t->buckets,0,sizeof t->buckets);
    t->hand=t->requests=t->misses=t->quiet=0;
}
/* Only at a new lookup, after any borrowed page has expired. Sustained
 * misses grow one block per window. A quiet workload gives blocks back. */
static void adapt(Tree *t) {
    if (t->ceiling==GROUP || ++t->requests<=256) return;
    if (t->misses>=16 && t->pages<t->ceiling) {
        Block *b=tree_alloc(t,LP_CACHE,sizeof *b);
        if (b) {
            t->blocks[t->pages/GROUP]=b;
            t->hand=t->pages;
            t->pages+=GROUP;
        } else t->stats.growthFailures++;
    }
    t->quiet=t->misses==0?t->quiet+1:0;
    if (t->quiet>=32 && t->pages>GROUP) {
        drop_block(t);
        t->quiet=0;
    }
    t->requests=1;
    t->misses=0;
}
static int cached(Tree *t,unsigned id) {
    adapt(t);
    for (unsigned link=t->buckets[id%BUCKETS];link;) {
        Slot *s=entry(t,link-1);
        if (s->tag==id+1) {
            s->recent=1;
            t->stats.hits++;
            return (int)link-1;
        }
        link=s->next;
    }
    if (t->ceiling>GROUP) t->misses++;
    return -1;
}
static unsigned victim_slot(Tree *t) {
    Slot *s;
    unsigned last;
#ifdef LP_INTERNAL_RAM32
    /* Retain shared branches during leaf streams. Periodically run ordinary
     * CLOCK so obsolete branches cannot remain pinned indefinitely. */
    unsigned prefer=(t->stats.reads+1)%64 ? 2*t->pages : 0;
#endif
    do {
        last=t->hand;
        if (++t->hand==t->pages) t->hand=0;
        s=entry(t,last);
#ifdef LP_INTERNAL_RAM32
        if (!s->tag) break;
        if (prefer) {
            prefer--;
            if (branch(&s->page)) continue;
        }
#endif
        if (!s->recent) break;
        s->recent=0;
    } while (1);
    if (s->tag) {
        invalidate(t,s->tag-1);
        t->stats.evictions++;
    }
    return last;
}
#ifdef LP_FRAMES
static unsigned large_alloc(Tree *,unsigned);
#include "frames.inc"
static void clear_workspace(Tree *t) {
    Frames *f=t->frames;
    if (!f) return;
    wipe(f->plain,sizeof f->plain);
    wipe(f->scratch,sizeof f->scratch);
    wipe(f->wire,sizeof f->wire);
    if (f->lz) wipe(f->lz,LZ4_sizeofState());
}
#endif
const char *tree_cause(Tree *t,const char *fallback) {
    return t && t->cause?t->cause:fallback;
}
static int valid(Tree *,const Page *);
#ifdef LP_FRAMES
static int read_framed_page(Tree *t,unsigned id,Page *p) {
    if (!frame_read(t,id,p) && get32(p->b)==sum(t,p->b) && (!t->wide || !valid(t,p))) return 0;
    if (t->sealed) {
        wipe(p,sizeof *p);
        clear_workspace(t);
    }
    return -1;
}
#endif
/* Fill an unlinked cache slot directly. Publish only after the page
 * passes the same checks as on the copying path. On failure its tag is
 * zero and sealed plaintext is wiped before control returns. */
static int load_slot(Tree *t,unsigned id) {
    if (id>=t->limit) return -1;
    unsigned last=victim_slot(t);
    Slot *s=entry(t,last);
    Page *p=&s->page;
#ifdef LP_FRAMES
    if (t->frames) {
        if (read_framed_page(t,id,p)) return -1;
    } else
#endif
    {
        t->stats.reads++;
        if (storage_read(&t->io,p,PS,(size_t)id*PS)) { t->cause="PERSIST.IO"; return -1; }
        p->units=1;
        memset(p->nonce,0,12);
        if (get32(p->b)!=sum(t,p->b)) return -1;
    }
    s->tag=id+1;
    s->steps=0;
    s->next=t->buckets[id%BUCKETS];
    t->buckets[id%BUCKETS]=last+1;
    return (int)last;
}
static int read_page(Tree *t,unsigned id,Page *p) {
    if (id>=VIRTUAL) {
        if (!t->frames || id-VIRTUAL>=t->nd) return -1;
        *p=t->dirty[id-VIRTUAL]->p;
        return 0;
    }
    if (!t->wide && id<t->limit && t->state[id]==3) {
        for (unsigned i=0;i<t->nd;i++) if (t->dirty[i]->id==id) {
            *p=t->dirty[i]->p;
            return 0;
        }
        /* A spilled staging page is stored at its final copy-on-write
         * address. It remains unpublished until the root is committed. */
        if (!t->spillCount) return -1;
    }
#ifdef LP_INTERNAL_RAM32
    if (t->frames && spill_find(t->frames->spills,id)>=0) return read_framed_page(t,id,p);
#endif
    int slot=cached(t,id);
    if (slot<0) slot=load_slot(t,id);
    if (slot<0) return -1;
    *p=entry(t,slot)->page;
    return 0;
}
static int write_page(Tree *t,unsigned id,Page *p) {
    invalidate(t,id);
    put32(p->b,sum(t,p->b));
    t->stats.written+=PS;
    if (storage_write(&t->io,p,PS,(size_t)id*PS)) { t->cause="PERSIST.IO"; return -1; }
    return 0;
}
/* Inactive base slots are kept in a free list inside the cleared payload.
 * Only the configured baseline survives transaction completion. */
static Dirty *dirty_get(Tree *t) {
    Dirty *d=t->spare;
    if (!d) return tree_alloc(t,LP_DIRTY,sizeof *d);
    memcpy(&t->spare,d->p.b,sizeof t->spare);
    memset(d,0,sizeof *d);
    t->spareCount--;
    return d;
}
static void dirty_put(Tree *t,Dirty *d) {
    if (t->spareCount>=t->dirtyBase) {
        tree_free(t,LP_DIRTY,d,sizeof *d);
        return;
    }
    if (t->sealed) wipe(d,sizeof *d);
    memcpy(d->p.b,&t->spare,sizeof t->spare);
    t->spare=d;
    t->spareCount++;
}
int tree_dirty_base(Tree *t,unsigned pages) {
    if (!t || t->begun || t->nd || t->dirtyBase || pages>MAXDIRTY ||
        (t->dirtyLimit && pages>t->dirtyLimit)) return -1;
    t->dirtyBase=pages;
    while (t->spareCount<pages) {
        Dirty *d=tree_alloc(t,LP_DIRTY,sizeof *d);
        if (!d) return -1;
        dirty_put(t,d);
    }
    return 0;
}
#include "spill.inc"
static int barrier(Tree *t) {
    t->stats.syncs++;
    if (!storage_sync(&t->io)) return 0;
    t->cause="PERSIST.IO";
    return -1;
}
static int valid(Tree *t,const Page *p) {
    int last=end(p);
    if (last<HEAD || last>PS || branch(p)>1 || (branch(p)&&last==HEAD)) return -1;
    for (int i=HEAD;i<last;) {
        const unsigned char *x=p->b+i;
        if (last-i<4 || get16(x)>256 || get16(x+2)>1728 ||
            (branch(p)&&get16(x+2)!=(t->sealed?16:4)) || i+size(x)>last) return -1;
        i+=size(x);
    }
    return 0;
}
static unsigned child(const unsigned char *x) { return get32(x+4+get16(x)); }
#ifdef LP_FRAMES
#include "large.inc"
#endif
static const unsigned char *root_nonce(Tree *t) {
    return t->wide?t->large.dir[t->seq%3]+8:NULL;
}
static const unsigned char *link_nonce(Tree *t,const unsigned char *x) {
    return t->wide?x+size(x)-12:NULL;
}
static int mismatch(Tree *t,const Page *p,unsigned id,const unsigned char *expected) {
    if (!t->wide || id>=VIRTUAL || !id) return 0;
    if (expected && !memcmp(p->nonce,expected,12)) return 0;
    t->cause="PERSIST.AUTH";
    return 1;
}
static int mark(Tree *t,unsigned id,unsigned char role,int depth,const unsigned char *expected) {
    if (id<2 || id>=t->limit || depth>HEIGHT) return -1;
    if (!t->frames && t->state[id]==1 && role==2) return 0;
    Page p;
    if (read_page(t,id,&p) || valid(t,&p)) return -1;
    if (t->sealed && memcmp(expected,p.nonce,12)) return -1;
    if (t->frames) {
        if ((t->state[id]&3)==1 && role==2 && t->state[id]>>2==p.units) return 0;
        for (unsigned i=id;i<id+p.units;i++) if (t->state[i]) return -1;
        memset(t->state+id,role,p.units);
        t->state[id]|=p.units<<2;
    } else {
        if (t->state[id]) return -1;
        t->state[id]=role;
    }
    if (branch(&p)) for (int i=HEAD;i<end(&p);i+=size(p.b+i))
        if (mark(t,child(p.b+i),role,depth+1,p.b+i+size(p.b+i)-(t->sealed?12:0))) return -1;
    return 0;
}
#ifdef LP_INTERNAL_RAM32
/* One typed, bounded owner. The board must map the entire section to
 * internal SRAM and provide the independent range symbols below. */
#include <stdatomic.h>
typedef union {
    struct {
        Tree owner;
        Frames frames;
        LZ4_stream_t lz;
        Block extra;
        Dirty dirty[MAXDIRTY];
        SpillBuffer spills;
        unsigned char busy[MAXDIRTY];
        int cached;
    } data;
    unsigned char extent[384*1024];
} InternalPool;
_Static_assert(sizeof(InternalPool)==384*1024,"RAM32 pool overflow");
static atomic_flag claimed=ATOMIC_FLAG_INIT;
#ifndef LP_RAM32_HOST_TEST
extern unsigned char __lp_sram_start[],__lp_sram_end[];
__attribute__((section(".lp_internal"),used))
#endif
static _Alignas(512) InternalPool pool;
static int internal_range(void) {
#ifndef LP_RAM32_HOST_TEST
    uintptr_t lo=(uintptr_t)__lp_sram_start,hi=(uintptr_t)__lp_sram_end;
    uintptr_t p=(uintptr_t)&pool;
    if (hi<lo || p<lo || p>hi || hi-p<sizeof pool) return 0;
#endif
    return 1;
}
static void *internal_take(void *ctx,LPRegion region,size_t n) {
    (void)ctx;
    if (region==LP_OWNER) {
        if (n!=sizeof(Tree) || !internal_range() || atomic_flag_test_and_set(&claimed)) return NULL;
        /* The linker may place this section in NOLOAD SRAM. */
        memset(&pool,0,sizeof pool);
        return &pool.data.owner;
    }
    if (region==LP_TRANSFORM) {
        if (n==sizeof(Frames)) return &pool.data.frames;
        if (n==sizeof(SpillBuffer)) return &pool.data.spills;
        if (n<=sizeof pool.data.lz) return &pool.data.lz;
    }
    if (region==LP_CACHE && n==sizeof(Block) && !pool.data.cached) {
        pool.data.cached=1;
        return &pool.data.extra;
    }
    if (region==LP_DIRTY && n==sizeof(Dirty)) {
        for (unsigned i=0;i<MAXDIRTY;i++) if (!pool.data.busy[i]) {
            pool.data.busy[i]=1;
            return &pool.data.dirty[i];
        }
    }
    return NULL;
}
static void internal_return(void *ctx,LPRegion region,void *p,size_t n) {
    (void)ctx; (void)n;
    if (region==LP_DIRTY) pool.data.busy[(Dirty *)p-pool.data.dirty]=0;
    if (region==LP_CACHE) pool.data.cached=0;
    if (region==LP_OWNER) {
        wipe(&pool,sizeof pool);
        atomic_flag_clear(&claimed);
    }
}
static const LPAllocator internal_allocator={NULL,internal_take,internal_return};
#endif
static Tree *open_impl(const char *path,int mapped,const char *method,const char *keyfile,
                       const LPDevice *device,int create,const LPAllocator *a,
                       const LPKeyRef *ref,const char **error,int wide) {
    if (error) *error="PERSIST.TREE_OPEN";
    if (ref && (!ref->valid || !ref->frame || ref->valid(ref)!=1)) {
        if (error) *error="PERSIST.DENIED";
        return NULL;
    }
#ifdef __NuttX__
    if (mapped) return NULL;
#endif
    if ((!path)==(!device) || (mapped && (device || method || keyfile)) || (create && !device)) return NULL;
    int legacy=wide<0;
    if (legacy && (create || (!ref && !keyfile))) return NULL;
    wide=!legacy && (wide || keyfile || ref);
    if (wide && ((!ref && !keyfile) || mapped || (!device && sizeof(off_t)<8))) return NULL;
    if (ref && (keyfile || mapped)) return NULL;
#ifdef LP_INTERNAL_RAM32
    if (a || !wide || legacy || !method || strcmp(method,"lz4")) {
        if (error) *error="PERSIST.PLAN";
        return NULL;
    }
    a=&internal_allocator;
#endif
    if (a && (!a->allocate || !a->release)) return NULL;
    Tree *t=reserve(a,LP_OWNER,sizeof *t);
    if (!t) { if (error) *error="PERSIST.ALLOCATION"; return NULL; }
    if (a) t->allocator=*a;
    t->wide=wide;
    t->legacy=legacy;
    t->blocks[0]=&t->base;
    t->pages=t->ceiling=GROUP;
#ifdef LP_INTERNAL_RAM32
    t->ceiling=MAX_CACHE;
#endif
    t->stats.nativeBytes=t->stats.nativePeak=sizeof *t;
    t->io.fd=-1;
#ifndef LP_ARM_CRC
    for (unsigned i=0;i<256;i++) {
        uint32_t c=i;
        for (int b=0;b<8;b++) c=(c>>1)^((c&1)?0xedb88320u:0);
        t->crc[0][i]=c;
    }
    for (int k=1;k<4;k++) for(unsigned i=0;i<256;i++) {
        uint32_t v=t->crc[k-1][i];
        t->crc[k][i]=t->crc[0][v&255]^(v>>8);
    }
#endif
    if (method || keyfile || ref) {
#ifdef LP_FRAMES
        t->frames=frames_open(t,method,keyfile,ref);
        if (!t->frames) goto fail;
        t->sealed=t->frames->sealed;
#else
        goto fail;
#endif
    }
    size_t bytes;
    if (storage_open(&t->io,path,mapped,device,t->frames!=NULL,wide?LARGE_MAX:MAXP,legacy) || storage_size(&t->io,&bytes) || (legacy && !bytes)) goto fail;
    t->limit=device?(unsigned)(bytes/(t->frames?512:PS)):MAXP;
#ifndef LP_INTERNAL_RAM32
    if (!device && !legacy && (!t->frames || (wide && keyfile))) t->dirtyLimit=MAXDIRTY;
#ifdef LP_FRAMES
    if (!device && t->frames && !t->sealed && !wide && !legacy &&
        t->frames->method!=PACK) t->dirtyLimit=MAXDIRTY;
#endif
#endif
    t->hint=2;
    if (device && create && !storage_blank(&t->io)) goto fail;
#ifdef LP_FRAMES
    if (wide) {
        if (!device) t->limit=LARGE_MAX;
        if (!t->sealed || t->limit<80 || large_open(t,device?create:!bytes,bytes,path)) goto fail;
        return t;
    }
#endif
    if (device?create:!bytes) {
        Page p={0};
        memcpy(p.b+4,"LPB1",4);
#ifdef LP_FRAMES
        if (t->frames) {
            unsigned slot=0;
            if (frame_write(t,&slot,&p,NULL)) goto fail;
            slot=1;
            if (frame_write(t,&slot,&p,NULL) || barrier(t)) goto fail;
        } else
#endif
        if (write_page(t,0,&p) || barrier(t)) goto fail;
        if (!device) {
            t->stats.syncs++;
            if (storage_created(path)) goto fail;
        }
    }
    storage_remap(&t->io);
    if (mapped && !t->io.map) goto fail;
    unsigned seq[2]={0},root[2]={0};
    unsigned char refs[2][12]={{0}};
    int best=-1;
    for (int i=0;i<2;i++) {
        Page p;
        if (read_page(t,i,&p) || memcmp(p.b+4,"LPB1",4)) {
            if (t->sealed) goto fail;
            continue;
        }
        memcpy(refs[i],p.b+16,12);
        seq[i]=get32(p.b+8);
        root[i]=get32(p.b+12);
        if ((seq[i]&1)!=(unsigned)i || (!!seq[i]!=!!root[i])) continue;
        if (best<0 || seq[i]>seq[best]) best=i;
    }
    if (best<0 || !online(&t->io)) goto fail;
    t->cause=NULL;
    t->seq=seq[best]; t->root=root[best];
    if (t->root && mark(t,t->root,1,0,refs[best])) goto fail;
    if (root[1-best] && mark(t,root[1-best],2,0,refs[1-best])) goto fail;
    return t;
fail:
    if (error && t->cause) *error=t->cause;
    tree_close(t);
    return NULL;
}
Tree *tree_open_alloc(const char *path,int mapped,const char *method,const char *keyfile,
                      const LPDevice *device,int create,const LPAllocator *a) {
    return open_impl(path,mapped,method,keyfile,device,create,a,NULL,NULL,0);
}
Tree *tree_open_key(const char *path,const LPDevice *device,int create,const char *method,
                    const LPKeyRef *ref,const char **error) {
    if (!ref) { if (error) *error="PERSIST.DENIED"; return NULL; }
    const LPAllocator *a=NULL;
#ifdef LP_PLATFORM_ALLOCATOR
    a=lp_platform_allocator();
#endif
    return open_impl(path,0,method,NULL,device,create,a,ref,error,0);
}
Tree *tree_open_large(const char *path,const LPDevice *device,int create,const char *method,
                      const char *keyfile,const LPKeyRef *ref,const char **error) {
    const LPAllocator *a=NULL;
#ifdef LP_PLATFORM_ALLOCATOR
    a=lp_platform_allocator();
#endif
    return open_impl(path,0,method,keyfile,device,create,a,ref,error,1);
}
Tree *tree_open_legacy(const char *path,const LPDevice *device,const char *method,
                       const char *keyfile,const LPKeyRef *ref,const char **error) {
    const LPAllocator *a=NULL;
#ifdef LP_PLATFORM_ALLOCATOR
    a=lp_platform_allocator();
#endif
    return open_impl(path,0,method,keyfile,device,0,a,ref,error,-1);
}
Tree *tree_open_checked(const char *path,int mapped,const char *method,const char *keyfile,
                        const LPDevice *device,const LPKeyRef *ref,const char **error) {
    const LPAllocator *a=NULL;
#ifdef LP_PLATFORM_ALLOCATOR
    a=lp_platform_allocator();
#endif
    return open_impl(path,mapped,method,keyfile,device,0,a,ref,error,0);
}
static void clear_keys(Tree *t) {
    if (t->wide && (t->large.batch.count || t->large.batch.failed))
        wipe(&t->large.batch,sizeof t->large.batch);
}
int tree_authorized(Tree *t) {
    if (!t) return 0;
    if (t->denied) return 0;
#ifdef LP_FRAMES
    Frames *f=t->frames;
    if (f && f->ref.valid && f->ref.valid(&f->ref)!=1) {
        clear_keys(t);
        t->denied=1;
        t->cause="PERSIST.DENIED";
#ifdef LP_INTERNAL_RAM32
        spill_clear(t);
#endif
        tree_cache_purge(t);
        return 0;
    }
#endif
    return 1;
}
static Tree *open_tree(const char *path,int mapped,const char *method,const char *keyfile,
                       const LPDevice *device,int create) {
    const LPAllocator *a=NULL;
#ifdef LP_PLATFORM_ALLOCATOR
    a=lp_platform_allocator();
#endif
    return tree_open_alloc(path,mapped,method,keyfile,device,create,a);
}
Tree *tree_open(const char *path,int mapped) { return open_tree(path,mapped,NULL,NULL,NULL,0); }
Tree *tree_open_frames(const char *path,const char *method,const char *keyfile) {
    return open_tree(path,0,method,keyfile,NULL,0);
}
Tree *tree_open_device(const LPDevice *d,int create,const char *method,const char *keyfile) {
    return d?open_tree(NULL,0,method,keyfile,d,create):NULL;
}
int tree_begin(Tree *t) {
    if (!t) return -1;
    t->seekPage=0;
    t->work=t->root;
    if (!tree_authorized(t)) return -1;
    t->cause=NULL;
    if (!online(&t->io)) { t->cause="PERSIST.IO"; return -1; }
    if (t->dead) return -1;
    t->begun=1;
#ifdef LP_FRAMES
    if (t->wide) {
        t->large.baseRewrites=(uint32_t)t->stats.spillRewrites;
        t->large.reverse=0;
    }
    t->dirtyClock=0;
#endif
    return 0;
}
void tree_abort(Tree *t) {
    if (!t) return;
    t->seekPage=0;
    clear_keys(t);
    t->begun=0;
    t->nr=t->pendingMerges=0;
#ifdef LP_INTERNAL_RAM32
    spill_clear(t);
#endif
    int had_dirty=t->nd!=0 || t->spillCount;
    while (t->nd) {
        Dirty *d=t->dirty[--t->nd];
        if (!t->frames && d->id) t->state[d->id]=0;
        dirty_put(t,d);
    }
    if (!t->frames && had_dirty) {
        for (unsigned i=2;i<t->limit;i++) {
            if (t->state[i]==3) t->state[i]=0;
            else if (t->state[i]==7) t->state[i]=1;
        }
        t->spillCount=0;
    }
#ifdef LP_FRAMES
    if (t->wide) {
        t->spillCount=0;
        t->large.count=t->large.removedCount=t->large.loaded=0;
    } else if (t->frames && t->dirtyLimit && had_dirty && !t->dead) {
        for (unsigned i=2;i<t->limit;i++) {
            if (t->state[i]&128) t->state[i]&=127;
            else if ((t->state[i]&3)==3) t->state[i]=0;
        }
        t->spillCount=0;
    }
#endif
    if (!t->wide && t->frames && !t->dead && had_dirty) {
        for (unsigned i=2;i<MAXP;i++) if ((t->state[i]&3)==3) t->state[i]=0;
    }
    t->work=t->root;
}
static int release_tree(Tree *t) {
    tree_abort(t);
    t->dirtyBase=0;
    while (t->spare) dirty_put(t,dirty_get(t));
    int failures=storage_close(&t->io);
    tree_cache_purge(t);
    LPAllocator a=t->allocator;
#ifdef LP_FRAMES
#ifdef LP_INTERNAL_RAM32
    if (t->frames && t->frames->spills)
        tree_free(t,LP_TRANSFORM,t->frames->spills,sizeof(SpillBuffer));
#endif
    frames_free(t,t->frames);
    if (t->sealed) wipe(t,sizeof *t);
#endif
    release(&a,LP_OWNER,t,sizeof *t);
    return failures;
}
void tree_close(Tree *t) {
    if (t) (void)release_tree(t);
}
int tree_sync_close(Tree **owner) {
    Tree *t=owner?*owner:NULL;
    if (!t) return LP_CLOSE_BUSY;
    if (t->dead) return LP_CLOSE_RECOVERY;
    if (t->begun || t->nd || t->nr) return LP_CLOSE_BUSY;
    if (t->legacy || !tree_authorized(t)) return LP_CLOSE_DENIED;
    *owner=NULL;
    int failures=storage_sync(&t->io)?LP_CLOSE_SYNC:0;
    return failures|release_tree(t);
}
static Dirty *copy_page(Tree *t,unsigned old) {
#ifdef LP_FRAMES
    if (t->frames) {
        if (old>=VIRTUAL) {
            unsigned slot=old-VIRTUAL;
            if (slot>=t->nd) return NULL;
            if (t->dirtyLimit) touch_framed(t,slot,1);
            return t->dirty[slot];
        }
        if (t->nd>=(t->dirtyLimit?t->dirtyLimit:MAXDIRTY)) { t->cause="PERSIST.DIRTY_LIMIT"; return NULL; }
        Dirty *d=dirty_get(t);
        if (!d) { t->cause="PERSIST.ALLOCATION"; return NULL; }
        if (old && read_page(t,old,&d->p)) { dirty_put(t,d); return NULL; }
        if (!old) put16(d->p.b+4,HEAD);
        d->id=VIRTUAL+t->nd; d->old=old;
        if (old && !t->wide && t->dirtyLimit && (t->state[old]&3)==3) {
            unsigned count=t->state[old]>>2;
            memset(t->state+old,0,count);
            d->old=0;
            t->spillCount--;
        }
        if (t->dirtyLimit) touch_framed(t,t->nd,0);
        t->dirty[t->nd++]=d;
        if (t->stats.peak<t->nd) t->stats.peak=t->nd;
        return d;
    }
#endif
    if (old && t->state[old]==3) {
        for (unsigned i=0;i<t->nd;i++) if (t->dirty[i]->id==old)
            return t->dirtyLimit?touch_dirty(t,i):t->dirty[i];
        if (t->spillCount && t->nd<t->dirtyLimit) {
            Dirty *d=dirty_get(t);
            if (!d) { t->cause="PERSIST.ALLOCATION"; return NULL; }
            if (read_page(t,old,&d->p)) { dirty_put(t,d); return NULL; }
            d->id=old;
            t->spillCount--;
            t->dirty[t->nd++]=d;
            if (t->stats.peak<t->nd) t->stats.peak=t->nd;
            return d;
        }
        return NULL;
    }
    if (t->nd>=(t->dirtyLimit?t->dirtyLimit:MAXDIRTY)) { t->cause="PERSIST.DIRTY_LIMIT"; return NULL; }
    for (unsigned i=2;i<t->limit;i++) {
        unsigned id=t->hint++;
        if (t->hint>=t->limit) t->hint=2;
        if (t->state[id]) continue;
        Dirty *d=dirty_get(t);
        if (!d) { t->cause="PERSIST.ALLOCATION"; return NULL; }
        if (old && read_page(t,old,&d->p)) { dirty_put(t,d); return NULL; }
        if (!old) put16(d->p.b+4,HEAD);
        d->id=id; d->old=old;
        t->state[id]=3;
        if (old && t->dirtyLimit) t->state[old]=7;
        t->dirty[t->nd++]=d;
        if (t->stats.peak<t->nd) t->stats.peak=t->nd;
        return d;
    }
    t->cause="PERSIST.CAPACITY";
    return NULL;
}
static int compare(const unsigned char *x,const Item *r) {
    return cmp(x+4,get16(x),r->key,r->n);
}
/* A dirty page remembers one known cell boundary, never a borrowed pointer.
 * Appends and forward update scans usually stay next to that cell. */
static int start_cell(const Page *p,const Dirty *d,const Item *r) {
    return d && d->hint && d->hint<end(p) && compare(p->b+d->hint,r)<=0 ? d->hint:HEAD;
}
static int locate(const Page *p,const Dirty *d,const Item *r) {
    int pos=start_cell(p,d,r);
    for (int i=pos+size(p->b+pos);i<end(p);i+=size(p->b+i)) {
        if (compare(p->b+i,r)>0) break;
        pos=i;
    }
    return pos;
}
typedef struct { unsigned left,right; int n; unsigned char key[256]; } Split;
/* Branch links carry at most a 12-byte nonce alongside the child id.
 * Pass spans so recursive edits never allocate a full Item for a link. */
typedef struct { const unsigned char *key,*value; int n,m; } Cell;
static void put_cell(unsigned char *p,const Cell *v) {
    put16(p,v->n); put16(p+2,v->m);
    memcpy(p+4,v->key,v->n);
    memcpy(p+4+v->n,v->value,v->m);
}
/* Width at a cell boundary in the logical page after the edit. */
static int edited_width(const unsigned char *p,int at,int pos,int skip,int add) {
    if (at==pos) return add;
    return size(p+(at<pos?at:at-add+skip));
}
static int replace(Tree *t,Dirty *d,int pos,int skip,const Cell *v,Split *out) {
    unsigned char *p=d->p.b;
    int used=end(&d->p),add=v?4+v->n+v->m:0,total=used-skip+add;
    out->left=d->id; out->right=0;
    if (total>PS) {
        /* Find the original split boundary without materializing a 6 KiB
         * combined page. Populate the new sibling before moving the left
         * tail, since both sides may still need bytes from the old page. */
        int cut=HEAD;
        if (t->wide && !branch(&d->p) && !skip && pos>=PS*2/3) cut=pos;
        else {
            int target=pos>PS*3/4?PS*7/8:total/2;
            while (cut<target) {
                int width=edited_width(p,cut,pos,skip,add);
                if (cut+width>target) break;
                cut+=width;
            }
        }
        if (total-cut>PS-HEAD) cut+=edited_width(p,cut,pos,skip,add);
        if (cut>PS || cut<=HEAD || total-cut>PS-HEAD) return -1;
        Dirty *right=copy_page(t,0);
        if (!right) return -1;
        right->p.b[6]=branch(&d->p);
        unsigned char *q=right->p.b+HEAD;
        if (cut<=pos) {
            memcpy(q,p+cut,pos-cut);
            put_cell(q+pos-cut,v);
            memcpy(q+pos-cut+add,p+pos+skip,used-pos-skip);
        } else {
            memcpy(q,p+(cut-add+skip),total-cut);
            memmove(p+pos+add,p+pos+skip,cut-pos-add);
            put_cell(p+pos,v);
        }
        put16(right->p.b+4,HEAD+total-cut);
        out->right=right->id; out->n=get16(q);
        memcpy(out->key,q+4,out->n);
        total=cut;
    } else {
        if (add!=skip) memmove(p+pos+add,p+pos+skip,used-pos-skip);
        if (v) put_cell(p+pos,v);
    }
    if (total<used) memset(p+total,0,used-total);
    put16(p+4,total);
    d->hint=pos<total?pos:HEAD;
    return 0;
}
static int insert_link(Tree *t,Dirty *d,int pos,const unsigned char *key,int n,unsigned id,Split *out) {
    unsigned char value[16]={0};
    put32(value,id);
    Cell link={key,value,n,t->sealed?16:4};
    return replace(t,d,pos,0,&link,out);
}
/* Retire a clean sibling only after the next root is durable. A staged
 * sibling keeps its dirty slot so framed virtual IDs never shift. */
static Dirty *staged(Tree *t,unsigned id) {
    if (id>=VIRTUAL) return id-VIRTUAL<t->nd?t->dirty[id-VIRTUAL]:NULL;
    if (!t->frames && id<t->limit && t->state[id]==3)
        for (unsigned i=0;i<t->nd;i++) if (t->dirty[i]->id==id) return t->dirty[i];
    return NULL;
}
static void retire(Tree *t,unsigned id,unsigned units) {
#ifdef LP_INTERNAL_RAM32
    spill_discard(t,id);
#endif
    Dirty *d=staged(t,id);
    if (d) {
        if (!t->frames) t->state[id]=0;
        d->id=0;
    } else if (t->frames && !t->wide && t->dirtyLimit && (t->state[id]&3)==3) {
        unsigned count=t->state[id]>>2;
        memset(t->state+id,0,count);
        t->spillCount--;
    } else if (!t->frames && t->state[id]==3) {
        t->state[id]=0;
        t->spillCount--;
    } else t->retired[t->nr++]=t->wide?(id<<4)|units:id;
}
static void rotate_retired(Tree *t) {
    while (t->nr) {
        unsigned id=t->retired[--t->nr];
        unsigned len=t->frames?t->state[id]>>2:1;
        for (unsigned i=0;i<len;i++) t->state[id+i]++;
    }
    t->merges+=t->pendingMerges;
    t->pendingMerges=0;
}
/* The left lower bound remains valid even if the left leaf became empty.
 * Keep the edited buffer whichever side the deleted key occupied. */
static int join_leaf(Tree *t,Page *parent,int pos,int other,Dirty *leaf,const Page *sibling) {
    if (t->nr>=MAXDIRTY) return 0;
    unsigned id=child(parent->b+other);
    Page *p=&leaf->p;
    int n=end(sibling)-HEAD,used=end(p);
    if (used+n>PS) return 0;
    if (pos<other) memcpy(p->b+used,sibling->b+HEAD,n);
    else {
        memmove(p->b+HEAD+n,p->b+HEAD,used-HEAD);
        memcpy(p->b+HEAD,sibling->b+HEAD,n);
        int tmp=pos; pos=other; other=tmp;
    }
    leaf->hint=0;
    put16(p->b+4,used+n);
    unsigned char *left=parent->b+pos;
    put32(left+4+get16(left),leaf->id);
    int drop=size(parent->b+other),len=end(parent)-drop;
    memmove(parent->b+other,parent->b+other+drop,len-other);
    memset(parent->b+len,0,drop);
    put16(parent->b+4,len);
    retire(t,id,sibling->units);
    t->pendingMerges++;
    return 1;
}
static int try_neighbor(Tree *t,Page *p,int pos,int other,Dirty *leaf) {
    Page sibling;
    unsigned adjacent=child(p->b+other);
    if (read_page(t,adjacent,&sibling) || branch(&sibling) ||
        mismatch(t,&sibling,adjacent,link_nonce(t,p->b+other))) return -1;
    return join_leaf(t,p,pos,other,leaf,&sibling);
}
static int merge_delete(Tree *t,Page *p,int pos,unsigned id) {
    Dirty *leaf=staged(t,id);
    if (!leaf || branch(&leaf->p) || end(&leaf->p)>PS/3) return 0;
    int right=pos+size(p->b+pos);
    if (right<end(p)) {
        int rc=try_neighbor(t,p,pos,right,leaf);
        if (rc) return rc;
    }
    if (pos==HEAD) return 0;
    int prev=HEAD;
    while (prev+size(p->b+prev)<pos) prev+=size(p->b+prev);
    return try_neighbor(t,p,pos,prev,leaf);
}
static void collapse(Tree *t) {
    Dirty *root=staged(t,t->work);
    if (!root || !branch(&root->p) || HEAD+size(root->p.b+HEAD)!=end(&root->p)) return;
    unsigned id=child(root->p.b+HEAD);
    if (staged(t,id)) {
        retire(t,root->id,0);
        t->work=id;
#ifdef LP_FRAMES
        if (t->spillDepth) t->spillDepth--;
#endif
    }
}
void tree_merge(Tree *t,int enabled) { if (t) t->merge=enabled!=0; }
static int edit(Tree *t,unsigned id,const Item *r,int remove,int depth,Split *out,const unsigned char *expected) {
    if (depth>HEIGHT) return -1;
    Dirty *d=copy_page(t,id);
    if (!d || (!d->hint && valid(t,&d->p)) || mismatch(t,&d->p,id,expected)) return -1;
    Page *p=&d->p;
    if (branch(p)) {
        int pos=locate(p,d,r);
        d->hint=pos;
        unsigned char *x=p->b+pos;
        Split sub;
        unsigned sub_id=child(x);
        if (edit(t,sub_id,r,remove,depth+1,&sub,link_nonce(t,x))) return -1;
        put32(x+4+get16(x),sub.left);
#ifdef LP_INTERNAL_RAM32
        if (sub_id!=sub.left) spill_discard(t,sub_id);
#endif
        if (remove && t->merge) {
            d->hint=0;
            if (merge_delete(t,p,pos,sub.left)<0) return -1;
        }
        if (!sub.right) { out->left=d->id; out->right=0; return 0; }
        return insert_link(t,d,pos+size(x),sub.key,sub.n,sub.right,out);
    }
#ifdef LP_FRAMES
    t->spillDepth=depth;
#endif
    int pos=start_cell(p,d,r);
    while (pos<end(p) && compare(p->b+pos,r)<0) pos+=size(p->b+pos);
    int n=pos<end(p) && !compare(p->b+pos,r)?size(p->b+pos):0;
    if (remove) return replace(t,d,pos,n,NULL,out);
    Cell cell={r->key,r->value,r->n,r->m};
    return replace(t,d,pos,n,&cell,out);
}
/* Only inspect fields that are inputs to this operation. A deletion
 * supplies a key alone, and continued scans supply no Item fields. */
static int input_key(Tree *t,const Item *r) {
    if (!t || !r) return -1;
    if ((unsigned)r->n>sizeof r->key) { t->cause="PERSIST.KEY_LIMIT"; return -1; }
    return 0;
}
/* Every structural change or spill clears this hint first. A virtual ID
 * names its staged slot. For classic files, use only the most recent page. */
static Dirty *sought_leaf(Tree *t,const Item *r) {
    unsigned id=t->seekPage;
    if (!id || !t->nd) return NULL;
    unsigned slot=id>=VIRTUAL?id-VIRTUAL:t->nd-1;
    if (slot>=t->nd) return NULL;
    Dirty *d=t->dirty[slot];
    int pos=t->seekOffset;
    if (d->id!=id || branch(&d->p) || pos<HEAD || pos>=end(&d->p) ||
        compare(d->p.b+pos,r)) return NULL;
    return d;
}
static int change_now(Tree *t,const Item *r,int remove) {
    if (input_key(t,r) || (unsigned)remove>1) return -1;
    if (!remove && (unsigned)r->m>sizeof r->value) { t->cause="PERSIST.VALUE_LIMIT"; return -1; }
    if (t->legacy) { t->cause="PERSIST.DENIED"; return -1; }
    if (!tree_authorized(t)) return -1;
    if (!remove && t->seekPage) {
        Dirty *d=sought_leaf(t,r);
        if (d && get16(d->p.b+t->seekOffset+2)==(unsigned)r->m) {
            /* Only the staged leaf changes. No page
             * allocation, link change or spill is needed for this write. */
            memcpy(d->p.b+t->seekOffset+4+r->n,r->value,r->m);
            d->hint=t->seekOffset;
#ifdef LP_FRAMES
            t->spillDepth=t->seekDepth;
            if (t->frames && t->dirtyLimit) touch_framed(t,d->id-VIRTUAL,1);
#endif
            return 0;
        }
    }
    t->seekPage=0;
    if (spill_pages(t,remove)) return -1;
    Split split;
    if (edit(t,t->work,r,remove,0,&split,root_nonce(t))) return -1;
    t->work=split.left;
    if (remove && t->merge) collapse(t);
    if (split.right) {
        Dirty *d=copy_page(t,0);
        if (!d) return -1;
        d->p.b[6]=1;
        Split unused;
        if (insert_link(t,d,HEAD,split.key,0,split.left,&unused) ||
            insert_link(t,d,end(&d->p),split.key,split.n,split.right,&unused)) return -1;
        /* Root separator is the first lower bound of the new sibling. */
        t->work=d->id;
#ifdef LP_FRAMES
        t->spillDepth++;
#endif
    }
    return 0;
}
/* Only the native compact-pair writer queues changes. Stop on the
 * first failure even if a callback catches an error from an indexed
 * read. Abort clears the remaining plaintext and the failure latch. */
int tree_flush_keys(Tree *t) {
    if (!t) return -1;
    if (!t->wide) return 0;
    KeyBatch *b=&t->large.batch;
    if (b->failed) return -1;
    if (!b->count) return 0;
    for (unsigned i=0;i<b->count;i++) {
        KeyEdit *e=&b->changes[b->order[i]];
        b->row.n=abs(e->length);
        memcpy(b->row.key,e->key,b->row.n);
        if (change_now(t,&b->row,e->length<0)) {
            clear_keys(t);
            b->failed=1;
            return -1;
        }
    }
    /* Start the next run near the leaves that are still resident. */
    t->large.reverse^=1;
    clear_keys(t);
    return 0;
}
int tree_change(Tree *t,const Item *r,int remove) {
    /* Primary records occupy a disjoint namespace. Drain before any
     * other write, including a general patch or job checkpoint. */
    if (t && t->wide && (t->large.batch.failed ||
        (t->large.batch.count && r && (r->n<=0 || r->key[0]!='r') && tree_flush_keys(t)))) return -1;
    return change_now(t,r,remove);
}
int tree_pair_change(Tree *t,const Item *r,int remove) {
    if (input_key(t,r) || (unsigned)remove>1 || r->n<11 || r->n>19 ||
        (r->key[0]!='z' && r->key[0]!='Z') || (!remove && r->m)) return -1;
    /* Avoid sorting on single writes and already-local workloads.
     * Count rewrites within this transaction, never previous activity. */
    if (!t->wide || !t->spillCount ||
        (uint32_t)t->stats.spillRewrites-t->large.baseRewrites<2*t->dirtyLimit)
        return change_now(t,r,remove);
    KeyBatch *b=&t->large.batch;
    if (b->failed || !tree_authorized(t)) return -1;
    if (b->count==KEY_BATCH && tree_flush_keys(t)) return -1;
    /* Upper bound keeps equal keys in caller order in both directions.
     * Shift 16-bit offsets only. */
    /* A packed integer occupies one, two or five bytes. Reverse the
     * order of groups only. Within each group, ascending keys let a
     * forward update remove old values before appending larger ones. */
    unsigned x=r->key[4];
    unsigned prefix=4+((x==16 || x==97)?5:x>=81?2:1);
    unsigned lo=0,hi=b->count;
    while (lo<hi) {
        unsigned mid=(lo+hi)/2;
        KeyEdit *e=&b->changes[b->order[mid]];
        int diff=cmp(e->key,abs(e->length),r->key,r->n);
        int descending=t->large.reverse && memcmp(e->key,r->key,prefix);
        if (descending?diff>=0:diff<=0) lo=mid+1;
        else hi=mid;
    }
    KeyEdit *e=&b->changes[b->count];
    memcpy(e->key,r->key,r->n);
    e->length=remove?-r->n:r->n;
    memmove(b->order+lo+1,b->order+lo,(b->count-lo)*sizeof *b->order);
    b->order[lo]=b->count++;
    return 0;
}
#include "read.inc"
#include "cursor.inc"
static int found_item(Item *r,const unsigned char *found) {
    r->n=get16(found); r->m=get16(found+2);
    memcpy(r->key,found+4,r->n);
    memcpy(r->value,found+4+r->n,r->m);
    return 1;
}
/* Find the nearest eligible pair. Direction zero requests an exact key. */
static int seek(Tree *t,unsigned id,Item *r,int dir,int strict,int depth,const unsigned char *expected) {
    if (depth>HEIGHT || (id>=VIRTUAL && !t->frames)) return -1;
    Dirty *d=staged(t,id);
    int slot=d?-1:borrow(t,id);
    if (!d && slot<0) return -1;
    const Page *p=d?&d->p:&entry(t,slot)->page;
    if (mismatch(t,p,id,expected)) return -1;
    if (branch(p)) {
        int i=d?locate(p,d,r):branch_pos(t,slot,r);
        while (i>=HEAD && i<end(p)) {
            /* Descending can evict a cached parent. Pass a private nonce
             * and reacquire that parent before following a sibling. */
            unsigned char nonce[12];
            if (t->wide) memcpy(nonce,link_nonce(t,p->b+i),12);
            int result=seek(t,child(p->b+i),r,dir,strict,depth+1,nonce);
            if (result || !dir) return result;
            if (!d) {
                slot=borrow(t,id);
                if (slot<0) return -1;
                p=&entry(t,slot)->page;
                if (mismatch(t,p,id,expected)) return -1;
            }
            if (dir>0) i+=size(p->b+i);
            else {
                int prev=HEAD;
                if (i==HEAD) break;
                while (prev+size(p->b+prev)<i) prev+=size(p->b+prev);
                i=prev;
            }
        }
        return 0;
    }
    const unsigned char *found=NULL;
    int first=dir<0?HEAD:(d?start_cell(p,d,r):lower_start(t,slot,r));
    for (int i=first;i<end(p);i+=size(p->b+i)) {
        int diff=compare(p->b+i,r);
        if ((!diff&&!strict) || (dir>0&&diff>0) || (dir<0&&diff<0)) {
            found=p->b+i;
            if (dir>=0) break;
        }
        if (diff>0) break;
    }
    if (!found) return 0;
    if (dir>0 && d && t->begun) {
        t->seekPage=id;
        t->seekOffset=found-p->b;
#ifdef LP_FRAMES
        t->seekDepth=depth;
#endif
    }
    return found_item(r,found);
}
static int find_now(Tree *t,Item *r,int dir,int strict,int primary) {
    if (input_key(t,r) || dir < -1 || dir>1 || (unsigned)strict>1 || (!dir && strict)) return -1;
    if (t->wide && (t->large.batch.failed || (!primary && t->large.batch.count &&
        (dir || !r->n || r->key[0]!='r') && tree_flush_keys(t)))) return -1;
    if (!tree_authorized(t)) return -1;
    if (dir>0 && strict && t->seekPage) {
        Dirty *d=sought_leaf(t,r);
        if (d) {
            int next=t->seekOffset+size(d->p.b+t->seekOffset);
            if (next<end(&d->p)) {
                t->seekOffset=next;
                return found_item(r,d->p.b+next);
            }
        }
    }
    t->seekPage=0;
    if(!dir && t->root && t->root==t->work && !t->nd) return point(t,r);
    return t->work?seek(t,t->work,r,dir,strict,0,root_nonce(t)):0;
}
int tree_find(Tree *t,Item *r,int dir,int strict) {
    return find_now(t,r,dir,strict,0);
}
int tree_primary_next(Tree *t,Item *r,int strict) {
    if (!r || r->n<1 || r->key[0]!='r') return -1;
    int rc=find_now(t,r,1,strict,1);
    if (rc==1 && (r->n<1 || r->key[0]!='r')) return 0;
    return rc;
}
#ifdef LP_FRAMES
/* Assign physical addresses bottom-up only after child sizes are known.
 * Every sealed parent binds each child's fresh nonce into its own payload. */
static int publish_node(Tree *t,unsigned virtual_id,unsigned char *ref,int depth) {
    if (depth>HEIGHT || virtual_id<VIRTUAL || virtual_id-VIRTUAL>=t->nd) return -1;
    Dirty *d=t->dirty[virtual_id-VIRTUAL];
    Page *p=&d->p;
    if (branch(p)) {
        for (int i=HEAD;i<end(p);i+=size(p->b+i)) {
            unsigned char *ptr=p->b+i+4+get16(p->b+i);
            unsigned sub=get32(ptr);
            if (sub>=VIRTUAL && publish_node(t,sub,ptr,depth+1)) return -1;
        }
    }
    unsigned loc=VIRTUAL;
    if (frame_write(t,&loc,p,t->sealed?ref+4:NULL)) return -1;
    put32(ref,loc);
    return 0;
}
static int publish_large(Tree *t) {
    unsigned seq=t->seq+1;
    if (prepare_large_spill(t,1)) return -1;
    unsigned char marker[32]={0},*next=directory(t,seq);
    put32(next,seq);
    put32(marker,seq);
    if (publish_node(t,t->work,next+4,0) ||
#ifdef LP_INTERNAL_RAM32
        spill_flush(t) ||
#endif
        stage_maps(t,next,1) ||
        meta_io(t,DIR_BASE+(seq%3)*META_UNITS,next,PS,1,marker+4) || barrier(t)) return -1;
#ifdef LP_CRASH_TEST
    if (getenv("LP_STOP_PAGES")) _exit(81);
#endif
    if (meta_io(t,seq&1,marker,32,1,NULL) || barrier(t)) { t->dead=1; return -2; }
#ifdef LP_CRASH_TEST
    if (getenv("LP_STOP_ROOT")) _exit(82);
#endif
    t->seq=seq;
    t->spillCount=0;
    t->root=t->work=get32(next+4);
    t->merges+=t->pendingMerges;
    t->pendingMerges=t->nr=0;
    while (t->nd) dirty_put(t,t->dirty[--t->nd]);
    return 0;
}
static int publish_frames(Tree *t) {
    Page root={0};
    memcpy(root.b+4,"LPB1",4);
    put32(root.b+8,t->seq+1);
    if (publish_node(t,t->work,root.b+12,0) || barrier(t)) return -1;
#ifdef LP_CRASH_TEST
    if (getenv("LP_STOP_PAGES")) _exit(81);
#endif
    unsigned slot=(t->seq+1)&1;
    if (frame_write(t,&slot,&root,NULL) || barrier(t)) { t->dead=1; return -2; }
#ifdef LP_CRASH_TEST
    if (getenv("LP_STOP_ROOT")) _exit(82);
#endif
    t->root=t->work=get32(root.b+12);
    t->seq++;
    for (unsigned i=2;i<MAXP;i++) {
        unsigned role=t->state[i]&3;
        if (t->dirtyLimit && (t->state[i]&128)) t->state[i]=(t->state[i]&127)+1;
        else if (role==2) t->state[i]=0;
        if (role==3) t->state[i]-=2;
    }
    t->spillCount=0;
    rotate_retired(t);
    while (t->nd) {
        Dirty *d=t->dirty[--t->nd];
        if (d->old) {
            unsigned len=t->state[d->old]>>2;
            for (unsigned i=d->old;i<d->old+len;i++) t->state[i]++;
        }
        dirty_put(t,d);
    }
    return 0;
}
#endif
static unsigned unit_bytes(Tree *t) {
#ifdef LP_FRAMES
    if (t->frames) return frame_unit(t);
#else
    (void)t;
#endif
    return PS;
}
TreeLimits tree_limits(Tree *t) {
    if (!t) return (TreeLimits){0};
    unsigned unit=unit_bytes(t);
    TreeLimits limits={sizeof(((Item *)0)->key),sizeof(((Item *)0)->value),
        t->dirtyLimit?t->dirtyLimit:MAXDIRTY,unit,(t->wide?LARGE_MAX:MAXP)*unit,t->limit*unit,
        t->frames!=NULL,fixed(&t->io),t->wide,spill_supported(t),t->dirtyLimit!=0};
    return limits;
}
int tree_limit(Tree *t,unsigned bytes,unsigned threshold) {
    if (!t) return -1;
    unsigned unit=unit_bytes(t);
    size_t extent;
    if (fixed(&t->io)) return threshold || (bytes && bytes!=t->io.length)?-1:0;
    unsigned max=t->wide?LARGE_MAX:MAXP;
    unsigned limit=bytes?bytes/unit:max;
    if (limit<(t->wide?80u:5u) || limit>max || bytes%unit || t->nd ||
        storage_size(&t->io,&extent) || extent>(limit*unit)) return -1;
    t->limit=limit;
    if (t->hint>=limit) t->hint=2;
    t->threshold=threshold;
    return 0;
}
/* Both generations and both publication slots must survive a trim. */
static unsigned protected_end(Tree *t,unsigned units) {
#ifdef LP_FRAMES
    if (t->wide) return large_end(t);
#endif
    while (units>2 && !t->state[units-1]) units--;
    return units;
}
int tree_filesystem_free(Tree *t,unsigned *bytes) {
#ifdef LP_STATVFS
    struct statvfs st;
    if (!t || fixed(&t->io) || fstatvfs(t->io.fd,&st) || !st.f_frsize) return -1;
    uint64_t block=st.f_frsize, count=st.f_bavail;
    if (count>UINT32_MAX/block) *bytes=UINT32_MAX;
    else *bytes=(unsigned)(count*block);
    return 0;
#else
    (void)t; (void)bytes;
    return -1;
#endif
}
int tree_space(Tree *t,Space *s) {
    if (!t || !s) return -1;
    size_t extent;
    unsigned unit=unit_bytes(t);
    if (t->dead || t->nd || storage_size(&t->io,&extent) || extent>(t->limit*unit)) return -1;
    memset(s,0,sizeof *s);
    s->fixedMedia=fixed(&t->io);
    s->unitBytes=unit;
    s->fileBytes=(unsigned)extent;
    s->limitBytes=t->limit*unit;
    s->metadataBytes=s->fileBytes<2*unit?s->fileBytes:2*unit;
    s->merges=t->merges;
    s->trims=t->trims;
    s->trimErrors=t->trimErrors;
#ifdef LP_FRAMES
    if (t->wide) return large_space(t,s);
#endif
    unsigned units=s->fileBytes/unit;
    for (unsigned i=2;i<units;i++) {
        switch (t->state[i]&3) {
        case 1: s->liveBytes+=unit; break;
        case 2: s->previousBytes+=unit; break;
        case 0: s->reusableBytes+=unit; break;
        }
    }
    unsigned end=protected_end(t,units)*unit;
    if (s->fileBytes>end) s->tailBytes=s->fileBytes-end;
    return 0;
}
/* Maintenance follows the durable root. Its failure never asks callers
 * to retry a transaction that already committed. */
static void trim_tail(Tree *t) {
    if (!t->threshold || fixed(&t->io)) return;
    size_t extent;
    unsigned unit=unit_bytes(t);
    if (storage_size(&t->io,&extent) || extent>(unit*t->limit)) {
        t->trimErrors++;
        return;
    }
    unsigned bytes=(unsigned)extent;
    unsigned end=protected_end(t,bytes/unit)*unit;
    if (end>=bytes || bytes-end<t->threshold) return;
    if (storage_shrink(&t->io,end) || barrier(t)) t->trimErrors++;
    else t->trims++;
}
static int commit_tree(Tree *t) {
    if (!t) return -1;
    if (t->legacy) { t->cause="PERSIST.DENIED"; return -1; }
    if (!tree_authorized(t)) return -1;
    if (!t->nd && !t->spillCount) return 0;
    if (t->dead || t->seq==UINT32_MAX) return -1;
#ifdef LP_FRAMES
    if (t->frames) {
        int rc=t->wide?publish_large(t):publish_frames(t);
        if (!rc) trim_tail(t);
        return rc;
    }
#endif
    for (unsigned i=0;i<t->nd;i++) {
        Dirty *d=t->dirty[i];
        if (d->id && write_page(t,d->id,&d->p)) return -1;
    }
    if (barrier(t)) return -1;
#ifdef LP_CRASH_TEST
    if (getenv("LP_STOP_PAGES")) _exit(81);
#endif
    Page p={0};
    memcpy(p.b+4,"LPB1",4);
    put32(p.b+8,t->seq+1);
    put32(p.b+12,t->work);
    if (write_page(t,(t->seq+1)&1,&p) || barrier(t)) {
        t->dead=1;
        return -2;
    }
#ifdef LP_CRASH_TEST
    if (getenv("LP_STOP_ROOT")) _exit(82);
#endif
    t->root=t->work;
    t->seq++;
    for (unsigned i=2;i<MAXP;i++) {
        if (t->state[i]==2) t->state[i]=0;
        else if (t->state[i]==7) t->state[i]=2;
        else if (t->state[i]==3) t->state[i]=1;
    }
    while (t->nd) {
        Dirty *d=t->dirty[--t->nd];
        if (d->id) t->state[d->id]=1;
        if (d->old) t->state[d->old]=2;
        dirty_put(t,d);
    }
    t->spillCount=0;
    rotate_retired(t);
    t->hint=2;
    trim_tail(t);
    storage_remap(&t->io);
    return 0;
}
int tree_commit(Tree *t) {
    if (t) t->seekPage=0;
    if (tree_flush_keys(t)) return -1;
    int rc=commit_tree(t);
    if (!rc) t->begun=0;
    return rc;
}
Metrics tree_metrics(Tree *t) {
    if (!t) return (Metrics){0};
#ifdef LP_FRAMES
    if (t->frames) t->stats.workspace=workspace(t->frames);
#endif
    t->stats.cachePages=t->pages;
    t->stats.cacheLimit=t->ceiling;
    t->stats.cacheBytes=t->pages*sizeof(Slot);
    return t->stats;
}

/* A pass resumes by branch byte offsets. No cache pointer survives a
 * step. A foreground publication invalidates the entire path. */
/* Avoid rewriting a tail page if there is no earlier run to take it. */
static unsigned dense_boundary(Tree *t) {
#ifdef LP_FRAMES
    if (t->wide) {
        unsigned live=get32(current_dir(t)+20);
        unsigned regions=(live+DIR_BASE+3*META_UNITS)/(REGION-MAP_AREA)+1;
        return live+MAP_BASE+regions*MAP_AREA;
    }
#endif
    unsigned dense=2;
    for (unsigned i=2;i<t->limit;i++) if ((t->state[i]&3)==1) dense++;
    return dense;
}
static int earlier_run(Tree *t,unsigned id,unsigned bound) {
#ifdef LP_FRAMES
    if (t->wide) {
        Page p;
        if (read_page(t,id,&p)) return -1;
        Large *v=&t->large;
        /* Probe one eligible region per inspection. The next publication
         * rebuilds the union and allocates from this same region. */
        for (unsigned r=0;r<REGIONS && first_data(r)<bound;r++) {
            unsigned char *d=descriptor(current_dir(t),r);
            if (d[0] && get16(d+4)<p.units) continue;
            if (v->loaded!=r+1 && load_union(t,r)) return -1;
            unsigned run=0;
            for (unsigned i=first_data(r);i<bound && i<region_end(t,r);i++) {
                if (used(v->map,i%REGION)) run=0;
                else if (++run>=p.units) { v->start=r; return 1; }
            }
            break;
        }
        return 0;
    }
#endif
    unsigned need=t->frames?t->state[id]>>2:1,run=0;
    for (unsigned i=2;i<bound;i++) {
        if (t->state[i]) run=0;
        else if (++run>=need) return 1;
    }
    return 0;
}
static int idle_leaf(Tree *t,unsigned *path,Page *page,int *relocate) {
    unsigned id=t->work;
    unsigned *pos=t->idlePos;
    int depth=0;
    unsigned char expected[HEIGHT+1][12];
    if (t->wide) memcpy(expected[0],root_nonce(t),12);
    *relocate=0;
    for (;;) {
        if (depth>HEIGHT || read_page(t,id,page) || mismatch(t,page,id,expected[depth])) return -1;
        path[depth]=id;
        if ((depth || !branch(page)) && !staged(t,id) && id>=t->idleHigh) {
            int found=earlier_run(t,id,id);
            if (found<0) return -1;
            if (found) *relocate=1;
        }
        if (!branch(page)) return depth;
        if (!pos[depth]) pos[depth]=HEAD;
        if (pos[depth]>= (unsigned)end(page)) {
            pos[depth]=0;
            if (!depth) return -2;
            id=path[--depth];
            if (read_page(t,id,page) || mismatch(t,page,id,expected[depth])) return -1;
            pos[depth]+=size(page->b+pos[depth]);
            continue;
        }
        if (depth==HEIGHT) return -1;
        if (t->wide) memcpy(expected[depth+1],link_nonce(t,page->b+pos[depth]),12);
        id=child(page->b+pos[depth++]);
    }
}
/* One leaf inspection. Join only on the right to keep the resume point
 * stable. Revisit a merged leaf while another sibling could still fit. */
static int idle_visit(Tree *t) {
    unsigned path[HEIGHT+1];
    Page page;
    int move;
    int depth=idle_leaf(t,path,&page,&move);
    if (depth==-2) return 0;
    if (depth<0) return -1;
    int used=end(&page),join=0,pos=0,right=0;
    if (depth) {
        pos=t->idlePos[depth-1];
        if (read_page(t,path[depth-1],&page)) return -1;
        right=pos+size(page.b+pos);
        if (right<end(&page) && t->nr<MAXDIRTY) {
            unsigned sibling=child(page.b+right);
            unsigned char nonce[12];
            if (t->wide) memcpy(nonce,link_nonce(t,page.b+right),12);
            if (read_page(t,sibling,&page) || branch(&page) || mismatch(t,&page,sibling,nonce)) return -1;
            join=used+end(&page)-HEAD<=PS;
        }
        if (!join) t->idlePos[depth-1]=right;
    }
    if (join || move) {
        Dirty *leaf=copy_page(t,path[depth]);
        if (!leaf) return -1;
        unsigned id=leaf->id;
        for (int i=depth-1;i>=0;i--) {
            Dirty *parent=copy_page(t,path[i]);
            if (!parent) return -1;
            int at=i==depth-1?pos:(int)t->idlePos[i];
            unsigned char *x=parent->p.b+at;
            put32(x+4+get16(x),id);
            if (join && i==depth-1 && join_leaf(t,&parent->p,at,right,leaf,&page)!=1) return -1;
            id=parent->id;
        }
        t->work=id;
        if (depth==1 && join) collapse(t);
    }
    return depth?1:0;
}
static int high_previous(Tree *t) {
#ifdef LP_FRAMES
    if (t->wide) {
        for (unsigned i=REGIONS;i>0;i--) {
            unsigned a=get16(descriptor(current_dir(t),i-1)+2);
            unsigned b=get16(descriptor(prior_dir(t),i-1)+2);
            if (a || b) return b>a;
        }
        return 0;
    }
#endif
    for (unsigned i=t->limit;i>2;) {
        unsigned role=t->state[--i]&3;
        if (role) return role==2 && earlier_run(t,t->root,i);
    }
    return 0;
}
int tree_compact(Tree *t,unsigned budget) {
    if (!t) return -1;
    t->seekPage=0;
    if (t->legacy) { t->cause="PERSIST.DENIED"; return -1; }
    if (!tree_authorized(t)) return -1;
    if (t->dead || !online(&t->io) || t->nd || !budget || budget>32) return -1;
    if (!t->root) return 0;
    if (!t->idleStarted || t->idleSeq!=t->seq) {
        memset(t->idlePos,0,sizeof t->idlePos);
        t->idleStarted=1;
        t->idleSweep=t->idleFinish=t->idleDone=0;
        t->idleHigh=dense_boundary(t);
    }
    if (t->idleDone) return 0;
    if (t->wide) t->large.count=t->large.loaded=t->large.start=0;
    t->work=t->root;
    int more=!t->idleFinish,rc=-1;
    while (more && budget-- && t->nd+HEIGHT+1<=MAXDIRTY) {
        more=idle_visit(t);
        if (more<0) goto fail;
        if (!more) break;
    }
    /* One relocation sweep after consolidation. Recompute the dense
     * boundary from published runs only, never from virtual frame IDs. */
    if (!more && !t->nd && !t->idleSweep) {
        unsigned dense=dense_boundary(t);
        if (dense<t->idleHigh) {
            t->idleSweep=1;
            t->idleFinish=0;
            t->idleHigh=dense;
            memset(t->idlePos,0,sizeof t->idlePos);
            more=1;
        }
    }
    /* One final root rotation can release the old high-water mark. */
    int rotate=!more && !t->nd && high_previous(t);
    if (!more && !t->nd && !rotate && t->root>=t->idleHigh)
        rotate=earlier_run(t,t->root,t->root);
    if (rotate<0) goto fail;
    if (rotate) {
        Dirty *root=copy_page(t,t->root);
        if (!root) goto fail;
        t->work=root->id;
    } else if (!more && t->nd) t->idleFinish=more=1;
    unsigned saved=t->threshold;
    if (!saved) t->threshold=1;
    if (t->nd) rc=tree_commit(t);
    else {
        rc=0;
        if (!more) { trim_tail(t); storage_remap(&t->io); }
    }
    t->threshold=saved;
    if (rc) goto fail;
    t->idleSeq=t->seq;
    t->idleDone=!more;
    return more;
fail:
    t->idleStarted=0;
    tree_abort(t);
    return rc;
}

/* One sample per job checkpoint. No polling or allocations per record. */
unsigned tree_pressure(const Tree *t,unsigned *dirty,int *spilled) {
    *dirty=t->nd;
    *spilled=t->spillCount!=0;
    return t->dirtyLimit;
}
