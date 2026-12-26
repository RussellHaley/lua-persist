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
#ifdef LP_MBED_SIM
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
typedef struct {
    unsigned char dir[3][PS],map[PS],other[PS];
    unsigned added[MAXDIRTY],removed[2*MAXDIRTY];
    unsigned start,loaded,count,removedCount;
} Large;
_Static_assert(sizeof(Large)<=MAXP,"allocation workspace");
typedef struct { unsigned char b[PS]; unsigned char nonce[12],units; } Page;
typedef struct { unsigned id,old; Page p; } Dirty;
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
#ifdef LP_INTERNAL_RAM32
    /* Positive for branch pressure, negative during leaf reuse. */
    int branchBudget;
#endif
    struct Frames *frames;
    int sealed;
    unsigned root,work,seq,hint,nd,limit,threshold,trims,trimErrors;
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
static void tree_free(Tree *t,LPRegion region,void *p,size_t bytes) {
#ifdef LP_FRAMES
    if (region==LP_DIRTY && t->sealed) {
        volatile unsigned char *data=p;
        for (size_t i=0;i<bytes;i++) data[i]=0;
    }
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
static void invalidate(Tree *t,unsigned id) {
    uint16_t *link=&t->buckets[id%BUCKETS];
    while (*link) {
        Slot *s=entry(t,*link-1);
        if (s->tag==id+1) {
            *link=s->next;
            s->tag=s->recent=0;
            return;
        }
        link=&s->next;
    }
}
static void clear_block(Block *b) {
    volatile unsigned char *p=(volatile unsigned char *)b;
    for (size_t i=0;i<sizeof *b;i++) p[i]=0;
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
#ifdef LP_INTERNAL_RAM32
    t->branchBudget=0;
#endif
    t->requests=t->misses=t->quiet=0;
    return 0;
}
#ifdef LP_FRAMES
static void clear_workspace(Tree *);
#endif
void tree_cache_purge(Tree *t) {
    if (!t) return;
#ifdef LP_FRAMES
    clear_workspace(t);
#ifdef LP_INTERNAL_RAM32
    t->branchBudget=0;
#endif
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
#ifdef LP_INTERNAL_RAM32
    if (t->branchBudget>0) t->branchBudget--;
    else if (t->branchBudget<0) t->branchBudget++;
#endif
    for (unsigned link=t->buckets[id%BUCKETS];link;) {
        Slot *s=entry(t,link-1);
        if (s->tag==id+1) {
            s->recent=1;
#ifdef LP_INTERNAL_RAM32
            /* A leaf hit signals reuse. Let CLOCK retain that working set. */
            if (!branch(&s->page)) t->branchBudget=-GROUP;
#endif
            t->stats.hits++;
            return (int)link-1;
        }
        link=s->next;
    }
    if (t->ceiling>GROUP) t->misses++;
    return -1;
}
static int remember(Tree *t,unsigned id,const Page *p,int pointRead) {
    Slot *s;
    unsigned last;
    (void)pointRead;
#ifdef LP_INTERNAL_RAM32
    /* A stream of leaves can evict the branches shared by later lookups.
     * Prefer branches for exact reads and under branch pressure. Periodically
     * run ordinary CLOCK so old branches cannot remain pinned indefinitely. */
    if (branch(p) && t->branchBudget>=0) t->branchBudget=GROUP;
    unsigned prefer=(pointRead || t->branchBudget>0) && t->stats.reads%64 ? 2*t->pages : 0;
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
    s->tag=id+1;
    s->steps=0;
    s->page=*p;
    s->next=t->buckets[id%BUCKETS];
    t->buckets[id%BUCKETS]=last+1;
    return (int)last;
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
static int load_slot(Tree *t,unsigned id,Page *p,int pointRead) {
    if (id>=t->limit) return -1;
    t->stats.reads++;
    size_t off=(size_t)id*PS;
#ifdef LP_FRAMES
    if (t->frames) {
        if (frame_read(t,id,p)) return -1;
    } else
#endif
    if (storage_read(&t->io,p,PS,off)) { t->cause="PERSIST.IO"; return -1; }
    if (!t->frames) { p->units=1; memset(p->nonce,0,12); }
    if (get32(p->b)!=sum(t,p->b) || (t->wide && valid(t,p))) return -1;
    return remember(t,id,p,pointRead);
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
        return -1;
    }
    int slot=cached(t,id);
    if (slot<0) return load_slot(t,id,p,0)<0?-1:0;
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
int tree_authorized(Tree *t) {
    if (!t) return 0;
    if (t->denied) return 0;
#ifdef LP_FRAMES
    Frames *f=t->frames;
    if (f && f->ref.valid && f->ref.valid(&f->ref)!=1) {
        t->denied=1;
        t->cause="PERSIST.DENIED";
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
    t->work=t->root;
    if (!tree_authorized(t)) return -1;
    t->cause=NULL;
    if (!online(&t->io)) { t->cause="PERSIST.IO"; return -1; }
    if (t->dead) return -1;
    t->begun=1;
    return 0;
}
void tree_abort(Tree *t) {
    if (!t) return;
    t->begun=0;
    t->nr=t->pendingMerges=0;
    int had_dirty=t->nd!=0;
    while (t->nd) {
        Dirty *d=t->dirty[--t->nd];
        if (!t->frames) t->state[d->id]=0;
        tree_free(t,LP_DIRTY,d,sizeof *d);
    }
    if (!t->wide && t->frames && !t->dead && had_dirty) {
        for (unsigned i=2;i<MAXP;i++) if ((t->state[i]&3)==3) t->state[i]=0;
    }
    t->work=t->root;
}
static int release_tree(Tree *t) {
    tree_abort(t);
    int failures=storage_close(&t->io);
    tree_cache_purge(t);
    LPAllocator a=t->allocator;
#ifdef LP_FRAMES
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
    if (t->frames) {
        if (old>=VIRTUAL) return old-VIRTUAL<t->nd?t->dirty[old-VIRTUAL]:NULL;
        if (t->nd>=MAXDIRTY) { t->cause="PERSIST.DIRTY_LIMIT"; return NULL; }
        Dirty *d=tree_alloc(t,LP_DIRTY,sizeof *d);
        if (!d) { t->cause="PERSIST.ALLOCATION"; return NULL; }
        if (old && read_page(t,old,&d->p)) { tree_free(t,LP_DIRTY,d,sizeof *d); return NULL; }
        if (!old) put16(d->p.b+4,HEAD);
        d->id=VIRTUAL+t->nd; d->old=old;
        t->dirty[t->nd++]=d;
        if (t->stats.peak<t->nd) t->stats.peak=t->nd;
        return d;
    }
    if (old && t->state[old]==3) {
        for (unsigned i=0;i<t->nd;i++) if (t->dirty[i]->id==old) return t->dirty[i];
        return NULL;
    }
    if (t->nd>=MAXDIRTY) { t->cause="PERSIST.DIRTY_LIMIT"; return NULL; }
    for (unsigned i=2;i<t->limit;i++) {
        unsigned id=t->hint++;
        if (t->hint>=t->limit) t->hint=2;
        if (t->state[id]) continue;
        Dirty *d=tree_alloc(t,LP_DIRTY,sizeof *d);
        if (!d) { t->cause="PERSIST.ALLOCATION"; return NULL; }
        if (old && read_page(t,old,&d->p)) { tree_free(t,LP_DIRTY,d,sizeof *d); return NULL; }
        if (!old) put16(d->p.b+4,HEAD);
        d->id=id; d->old=old;
        t->state[id]=3;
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
static int locate(const Page *p,const Item *r) {
    int pos=HEAD;
    for (int i=HEAD;i<end(p);i+=size(p->b+i)) {
        if (compare(p->b+i,r)>0) break;
        pos=i;
    }
    return pos;
}
typedef struct { unsigned left,right; int n; unsigned char key[256]; } Split;
static int replace(Tree *t,Dirty *d,int pos,int skip,const Item *v,Split *out) {
    unsigned char buf[PS+2000];
    unsigned char *p=d->p.b;
    int total=end(&d->p)-skip;
    memcpy(buf,p,pos);
    int add=0;
    if (v) {
        put16(buf+pos,v->n); put16(buf+pos+2,v->m);
        memcpy(buf+pos+4,v->key,v->n);
        memcpy(buf+pos+4+v->n,v->value,v->m);
        add=4+v->n+v->m;
    }
    memcpy(buf+pos+add,p+pos+skip,total-pos);
    total+=add;
    out->left=d->id; out->right=0;
    if (total>PS) {
        int split=HEAD;
        /* Leave less slack behind a growing run of ordered keys. */
        int target=pos>PS*3/4?PS*7/8:total/2;
        while (split+size(buf+split)<=target) split+=size(buf+split);
        /* Ordered inserts may precede a small schema/revision suffix.
         * Leave the populated prefix intact, including large records. */
        if (t->wide && !branch(&d->p) && !skip && pos>=PS*2/3) split=pos;
        if (total-split>PS-HEAD) split+=size(buf+split);
        if (split>PS || split<=HEAD || total-split>PS-HEAD) return -1;
        Dirty *right=copy_page(t,0);
        if (!right) return -1;
        right->p.b[6]=branch(&d->p);
        memcpy(right->p.b+HEAD,buf+split,total-split);
        put16(right->p.b+4,HEAD+total-split);
        out->right=right->id; out->n=get16(buf+split);
        memcpy(out->key,buf+split+4,out->n);
        total=split;
    }
    memcpy(p,buf,total);
    memset(p+total,0,PS-total);
    put16(p+4,total);
    return 0;
}
/* Retire a clean sibling only after the next root is durable. A staged
 * sibling keeps its dirty slot so framed virtual IDs never shift. */
static Dirty *staged(Tree *t,unsigned id) {
    if (id>=VIRTUAL) return id-VIRTUAL<t->nd?t->dirty[id-VIRTUAL]:NULL;
    if (!t->frames && t->state[id]==3)
        for (unsigned i=0;i<t->nd;i++) if (t->dirty[i]->id==id) return t->dirty[i];
    return NULL;
}
static void retire(Tree *t,unsigned id,unsigned units) {
    Dirty *d=staged(t,id);
    if (d) {
        if (!t->frames) t->state[id]=0;
        d->id=0;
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
    }
}
void tree_merge(Tree *t,int enabled) { if (t) t->merge=enabled!=0; }
static int edit(Tree *t,unsigned id,const Item *r,int remove,int depth,Split *out,const unsigned char *expected) {
    if (depth>HEIGHT) return -1;
    Dirty *d=copy_page(t,id);
    if (!d || valid(t,&d->p) || mismatch(t,&d->p,id,expected)) return -1;
    Page *p=&d->p;
    if (branch(p)) {
        int pos=locate(p,r);
        unsigned char *x=p->b+pos;
        Split sub;
        if (edit(t,child(x),r,remove,depth+1,&sub,link_nonce(t,x))) return -1;
        put32(x+4+get16(x),sub.left);
        if (remove && t->merge && merge_delete(t,p,pos,sub.left)<0) return -1;
        if (!sub.right) { out->left=d->id; out->right=0; return 0; }
        Item entry={.n=sub.n,.m=t->sealed?16:4};
        memcpy(entry.key,sub.key,sub.n);
        put32(entry.value,sub.right);
        return replace(t,d,pos+size(x),0,&entry,out);
    }
    int pos=HEAD;
    while (pos<end(p) && compare(p->b+pos,r)<0) pos+=size(p->b+pos);
    int n=pos<end(p) && !compare(p->b+pos,r)?size(p->b+pos):0;
    return replace(t,d,pos,n,remove?NULL:r,out);
}
/* Only inspect fields that are inputs to this operation. A deletion
 * supplies a key alone, and continued scans supply no Item fields. */
static int input_key(Tree *t,const Item *r) {
    if (!t || !r) return -1;
    if ((unsigned)r->n>sizeof r->key) { t->cause="PERSIST.KEY_LIMIT"; return -1; }
    return 0;
}
int tree_change(Tree *t,const Item *r,int remove) {
    if (input_key(t,r) || (unsigned)remove>1) return -1;
    if (!remove && (unsigned)r->m>sizeof r->value) { t->cause="PERSIST.VALUE_LIMIT"; return -1; }
    if (t->legacy) { t->cause="PERSIST.DENIED"; return -1; }
    if (!tree_authorized(t)) return -1;
    Split split;
    if (edit(t,t->work,r,remove,0,&split,root_nonce(t))) return -1;
    t->work=split.left;
    if (remove && t->merge) collapse(t);
    if (split.right) {
        Dirty *d=copy_page(t,0);
        if (!d) return -1;
        d->p.b[6]=1;
        Item entry={.m=t->sealed?16:4};
        put32(entry.value,split.left);
        Split unused;
        if (replace(t,d,HEAD,0,&entry,&unused)) return -1;
        entry.n=split.n;
        memcpy(entry.key,split.key,split.n);
        put32(entry.value,split.right);
        if (replace(t,d,end(&d->p),0,&entry,&unused)) return -1;
        /* Root separator is the first lower bound of the new sibling. */
        t->work=d->id;
    }
    return 0;
}
#include "read.inc"
#include "cursor.inc"
/* Find the nearest eligible pair. Direction zero requests an exact key. */
static int seek(Tree *t,unsigned id,Item *r,int dir,int strict,int depth,const unsigned char *expected) {
    Page p;
    /* Pages are checked on open and generated in-process. Cache hits do
     * not need another walk of every entry. */
    if (depth>HEIGHT || read_page(t,id,&p) || mismatch(t,&p,id,expected)) return -1;
    if (branch(&p)) {
        int i=locate(&p,r);
        while (i>=HEAD && i<end(&p)) {
            int result=seek(t,child(p.b+i),r,dir,strict,depth+1,link_nonce(t,p.b+i));
            if (result || !dir) return result;
            if (dir>0) i+=size(p.b+i);
            else {
                int prev=HEAD;
                if (i==HEAD) break;
                while (prev+size(p.b+prev)<i) prev+=size(p.b+prev);
                i=prev;
            }
        }
        return 0;
    }
    const unsigned char *found=NULL;
    for (int i=HEAD;i<end(&p);i+=size(p.b+i)) {
        int diff=compare(p.b+i,r);
        if ((!diff&&!strict) || (dir>0&&diff>0) || (dir<0&&diff<0)) {
            found=p.b+i;
            if (dir>=0) break;
        }
        if (diff>0) break;
    }
    if (!found) return 0;
    r->n=get16(found); r->m=get16(found+2);
    memcpy(r->key,found+4,r->n);
    memcpy(r->value,found+4+r->n,r->m);
    return 1;
}
int tree_find(Tree *t,Item *r,int dir,int strict) {
    if (input_key(t,r) || dir < -1 || dir>1 || (unsigned)strict>1 || (!dir && strict)) return -1;
    if (!tree_authorized(t)) return -1;
    if(!dir && t->root && t->root==t->work && !t->nd) return point(t,r);
    return t->work?seek(t,t->work,r,dir,strict,0,root_nonce(t)):0;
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
    Large *v=&t->large;
    v->count=v->removedCount=v->loaded=0;
    unsigned char marker[32]={0},*next=directory(t,seq);
    memcpy(next,current_dir(t),PS);
    put32(next,seq);
    put32(marker,seq);
    if (publish_node(t,t->work,next+4,0) || stage_maps(t,next) ||
        meta_io(t,DIR_BASE+(seq%3)*META_UNITS,next,PS,1,marker+4) || barrier(t)) return -1;
#ifdef LP_CRASH_TEST
    if (getenv("LP_STOP_PAGES")) _exit(81);
#endif
    if (meta_io(t,seq&1,marker,32,1,NULL) || barrier(t)) { t->dead=1; return -2; }
#ifdef LP_CRASH_TEST
    if (getenv("LP_STOP_ROOT")) _exit(82);
#endif
    t->seq=seq;
    t->root=t->work=get32(next+4);
    t->merges+=t->pendingMerges;
    t->pendingMerges=t->nr=0;
    while (t->nd) tree_free(t,LP_DIRTY,t->dirty[--t->nd],sizeof(Dirty));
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
        if (role==2) t->state[i]=0;
        if (role==3) t->state[i]-=2;
    }
    rotate_retired(t);
    while (t->nd) {
        Dirty *d=t->dirty[--t->nd];
        if (d->old) {
            unsigned len=t->state[d->old]>>2;
            for (unsigned i=d->old;i<d->old+len;i++) t->state[i]++;
        }
        tree_free(t,LP_DIRTY,d,sizeof *d);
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
        MAXDIRTY,unit,(t->wide?LARGE_MAX:MAXP)*unit,t->limit*unit,t->frames!=NULL,fixed(&t->io),t->wide};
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
    if (!t->nd) return 0;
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
    for (unsigned i=2;i<MAXP;i++) if (t->state[i]==2) t->state[i]=0;
    while (t->nd) {
        Dirty *d=t->dirty[--t->nd];
        if (d->id) t->state[d->id]=1;
        if (d->old) t->state[d->old]=2;
        tree_free(t,LP_DIRTY,d,sizeof *d);
    }
    rotate_retired(t);
    t->hint=2;
    trim_tail(t);
    storage_remap(&t->io);
    return 0;
}
int tree_commit(Tree *t) {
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
