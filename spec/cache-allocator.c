#include "tree.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { size_t live; int fail,deny,freed[4]; } Pool;
static void *take(void *ctx,LPRegion region,size_t n) {
    Pool *pool=ctx;
    if ((pool->fail && !--pool->fail) || (int)region==pool->deny) return NULL;
    void *p=malloc(n);
    assert(p);
    pool->live+=n;
    return memset(p,0xaa,n);
}
static void give(void *ctx,LPRegion region,void *p,size_t n) {
    Pool *pool=ctx;
    assert(pool->live>=n);
    pool->live-=n;
    pool->freed[region]++;
    if (region!=LP_OWNER)
        for (size_t i=0;i<n;i++) assert(((unsigned char *)p)[i]==0);
    free(p);
}
static Item row(unsigned i) {
    Item x={.n=2,.m=500};
    x.key[0]=i>>8;
    x.key[1]=i;
    memset(x.value,i%251,x.m);
    return x;
}
static void read_many(Tree *t,int count,int stride) {
    assert(!tree_begin(t));
    for (int i=0;i<count;i++) {
        unsigned id=(i*stride)%1000;
        Item q=row(id);
        memset(q.value,0,sizeof q.value);
        assert(tree_find(t,&q,0,0)==1 && q.m==500 && q.value[55]==id%251);
    }
    tree_abort(t);
}
int main(int argc,char **argv) {
    assert(argc==3);
    Pool pool={.deny=-1};
    LPAllocator a={&pool,take,give};
    for (int i=1;i<=3;i++) {
        pool.fail=i;
        assert(!tree_open_alloc(argv[1],0,"lz4",argv[2],NULL,0,&a) && !pool.live);
    }
    Tree *t=tree_open_alloc(argv[1],0,"lz4",argv[2],NULL,0,&a);
    assert(t && tree_cache_limit(t,17)<0 && tree_cache_limit(t,2064)<0);
    for (int j=0;j<1000;j+=20) {
        assert(!tree_begin(t));
        for (int i=j;i<j+20;i++) {
            Item r=row(i);
            assert(!tree_change(t,&r,0));
        }
        assert(!tree_commit(t));
    }
    pool.deny=LP_DIRTY;
    Item x=row(11);
    assert(!tree_begin(t) && tree_change(t,&x,1)<0);
    tree_abort(t);
    pool.deny=LP_CACHE;
    assert(!tree_cache_limit(t,128));
    read_many(t,2000,43);
    Metrics m=tree_metrics(t);
    assert(m.growthFailures && m.cachePages==16 && pool.live==m.nativeBytes);
    pool.deny=-1;
    read_many(t,3000,43);
    m=tree_metrics(t);
    assert(m.cachePages==128 && pool.live==m.nativeBytes);
    read_many(t,18000,0);
    assert(tree_metrics(t).cachePages<128);
    assert(!tree_cache_limit(t,32) && tree_metrics(t).cachePages==32);
    tree_cache_purge(t);
    assert(tree_metrics(t).cachePages==16);
    read_many(t,1000,43);
    assert(tree_metrics(t).cachePages==32);
    tree_close(t);
    assert(!pool.live);
    for (int i=0;i<4;i++) assert(pool.freed[i]);
    puts("PASS allocator failures, eviction, idle decay, pressure, purge, regrowth, cleared buffers, release");
}
