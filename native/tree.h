#ifndef LP_TREE_H
#define LP_TREE_H
#include <stdint.h>
#include <stddef.h>
#include "storage.h"
typedef struct Tree Tree;
/* A trusted host issues and validates the full tuple. The context and
 * provider slot must outlive all copies. Never reuse a revoked epoch.
 * frame: wire[0:32] AAD (fresh 12-byte nonce at 16 on seal), tag at
 * 32, ciphertext at 48. Return 0 success, 1 failed authentication,
 * negative provider failure. Plaintext must not escape failed opens. */
typedef struct LPKeyRef {
    void *context;
    uint64_t device,profile,generation,epoch;
    int (*valid)(const struct LPKeyRef *);
    int (*frame)(const struct LPKeyRef *,unsigned char *wire,
                 unsigned char *plain,int seal,int length);
} LPKeyRef;
struct lua_State;
void lp_push_key(struct lua_State *,const LPKeyRef *);
Tree *tree_open_key(const char *,const LPDevice *,int,const char *,const LPKeyRef *,const char **);
int tree_authorized(Tree *);
const char *tree_cause(Tree *,const char *);
/* All encrypted opens use LPS3. Only this migration entry reads LPF1/LPB2. */
Tree *tree_open_legacy(const char *,const LPDevice *,const char *,const char *,const LPKeyRef *,const char **);
Tree *tree_open_large(const char *path,const LPDevice *,int create,const char *method,
                      const char *keyfile,const LPKeyRef *,const char **error);
Tree *tree_open_checked(const char *,int,const char *,const char *,const LPDevice *,const LPKeyRef *,const char **);
/* Callbacks are per owner. Return suitably aligned memory or NULL.
 * Context remains valid through close. No reentry from either callback. */
typedef enum { LP_OWNER, LP_DIRTY, LP_TRANSFORM, LP_CACHE } LPRegion;
typedef struct {
    void *context;
    void *(*allocate)(void *,LPRegion,size_t);
    void (*release)(void *,LPRegion,void *,size_t);
} LPAllocator;
/* Define LP_PLATFORM_ALLOCATOR to install board policy for ordinary opens. */
#ifdef LP_PLATFORM_ALLOCATOR
const LPAllocator *lp_platform_allocator(void);
#endif
Tree *tree_open_alloc(const char *path,int mapped,const char *method,const char *keyfile,
                      const LPDevice *device,int create,const LPAllocator *allocator);
typedef struct {
    unsigned char key[256], value[1728];
    int n, m;
} Item;
typedef struct {
    uint64_t reads,written,syncs;
    uint64_t frameWrites,frameBytes,metadataReads,metadataWrites,metadataBytes;
    uint64_t dirtySpills,spillBytes,spillRewrites;
    uint64_t bufferedSpills,bufferedReads,elidedSpills;
    unsigned long peak,workspace,nativeBytes,nativePeak,cachePages,cacheBytes,cacheLimit,hits,evictions,growthFailures;
} Metrics;
/* create!=0 requires a blank fixed range. Existing media must open with zero. */
Tree *tree_open_device(const LPDevice *,int create,const char *method,const char *keyfile);
Tree *tree_open(const char *path,int mapped);
Tree *tree_open_frames(const char *,const char *,const char *);
void tree_close(Tree *);
/* Idle writable owner only. Negative rejection preserves *owner. Otherwise
 * consumes it, sets it to NULL and returns zero or ORed failure bits.
 * Never retry a descriptor close. No directory or publication guarantee. */
enum { LP_CLOSE_BUSY=-1, LP_CLOSE_DENIED=-2, LP_CLOSE_RECOVERY=-3,
       LP_CLOSE_SYNC=1, LP_CLOSE_UNMAP=2, LP_CLOSE_FD=4 };
int tree_sync_close(Tree **owner);
int tree_compact(Tree *,unsigned);
void tree_merge(Tree *,int);
int tree_begin(Tree *);
void tree_abort(Tree *);
int tree_commit(Tree *);
/* Internal compact writer. Only empty z/Z entries may be queued. The
 * r-only iterator can skip them. Finish before leaving the bulk step. */
int tree_pair_change(Tree *,const Item *,int remove);
int tree_primary_next(Tree *,Item *,int strict);
int tree_flush_keys(Tree *);
/* Key input is 0..256 bytes. Put values are 0..1728 bytes.
 * Deletes ignore m. Boolean flags take 0 or 1. Negative status means
 * failure: abort the transaction before reusing an owner after a failure.
 * Find uses -1/0/+1 for predecessor/exact/successor, strict only for +/-1.
 * Zero-initialize each cursor, keep it private to one read transaction and
 * pass the initial key only on the first call. Never edit cursor fields. */
int tree_change(Tree *,const Item *,int remove);
int tree_find(Tree *,Item *,int direction,int strict);
typedef struct { unsigned char nonce[11][12]; unsigned page[11]; uint16_t offset[11]; int depth; } TreeCursor;
int tree_next(Tree *,TreeCursor *,Item *,int);
typedef struct {
    unsigned fileBytes,limitBytes,liveBytes,previousBytes,reusableBytes,tailBytes;
    unsigned metadataBytes,fixedMedia,merges,trims,trimErrors,unitBytes;
} Space;
int tree_limit(Tree *,unsigned,unsigned);
int tree_filesystem_free(Tree *,unsigned *bytes);
/* File owners, between transactions. 0 disables spilling; otherwise
 * accepts 16..the build's maximum dirty-page count. */
int tree_dirty_limit(Tree *,unsigned pages);
int tree_dirty_base(Tree *,unsigned pages);
unsigned tree_pressure(const Tree *,unsigned *dirty,int *spilled);
typedef struct {
    unsigned keyBytes,valueBytes,dirtyPages,unitBytes,volumeBytes,limitBytes;
    int framed,fixedMedia,largeVolume,spillSupported,spillEnabled;
} TreeLimits;
TreeLimits tree_limits(Tree *);
int tree_space(Tree *,Space *);
Metrics tree_metrics(Tree *);
/* Single owner, between transactions. 16..2048 pages in steps of 16.
 * LP_INTERNAL_RAM32 accepts 16 or 32, defaults to a 32-page ceiling,
 * and supports one encrypted LZ4 LPS3 owner with 34 dirty pages.
 * Purge clears page blocks and the frame/LZ4 working buffers. */
int tree_cache_limit(Tree *,unsigned pages);
void tree_cache_purge(Tree *);
#endif
