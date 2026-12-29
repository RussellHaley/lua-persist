/* White-box cache test. Read synthetic pages through the production slot loader. */
#include <assert.h>
#include <stdio.h>
#include "tree.c"
static int ready(void *ctx) { (void)ctx; return 0; }
static int read_fixture(void *ctx,uint32_t id,uint32_t count,void *dst) {
    assert(count==1);
    unsigned char *p=dst;
    memset(p,0,PS);
    if (id<100) {
        p[6]=1;
        memcpy(p+100,"branch-marker",13);
    }
    put32(p,sum(ctx,p));
    return 0;
}
static Tree *setup(unsigned pages) {
    Tree *t=internal_take(NULL,LP_OWNER,sizeof(Tree));
    assert(t);
    t->allocator=internal_allocator;
    t->pages=t->ceiling=pages;
    t->blocks[0]=&t->base;
    if (pages>GROUP) t->blocks[1]=internal_take(NULL,LP_CACHE,sizeof(Block));
    t->limit=102;
    t->io.length=t->limit*PS;
    t->io.device=(LPDevice){.context=t,.count=t->limit,.sectorBytes=PS,
        .ready=ready,.read=read_fixture};
    for (unsigned i=0;i<pages;i++) assert(load_slot(t,i+2)==(int)i);
    assert(!t->hand);
    return t;
}
static void purge(Tree *t) {
    tree_cache_purge(t);
    assert(t->pages==GROUP && !t->blocks[1]);
    for (unsigned i=0;i<GROUP;i++) assert(!entry(t,i)->tag);
    Block empty={0};
    assert(!memcmp(&t->base,&empty,sizeof empty));
    assert(!memcmp(&pool.data.extra,&empty,sizeof empty));
    internal_return(NULL,LP_OWNER,t,sizeof *t);
}
static void expect_zero(const void *bytes,size_t n) {
    const unsigned char *p=bytes;
    for (size_t i=0;i<n;i++) assert(p[i]==0);
}
static int revoked(const LPKeyRef *ref) { (void)ref; return 0; }
static void pending_keys(void) {
    Tree *t=setup(GROUP);
    Frames frames={.sealed=1,.method=LZ4_PAGE};
    t->wide=t->sealed=t->begun=1;
    t->frames=&frames;
    t->dirtyLimit=32;
    t->spillCount=1;
    t->stats.spillRewrites=64;
    Item k={.n=11,.key={'Z',0,1,2,17,18,'i',0,0,0,1}};
    assert(!tree_pair_change(t,&k,0) && t->large.batch.count==1);
    /* Denial must remove staged keys even before transaction teardown. */
    frames.ref.valid=revoked;
    assert(!tree_authorized(t));
    expect_zero(&t->large.batch,sizeof t->large.batch);
    tree_abort(t);
    t->frames=NULL;
    purge(t);
    puts("PASS RAM32 pending key revocation and wipe");
}
static void spill_failures(void) {
    Tree *t=setup(GROUP);
    SpillBuffer *buffer=&pool.data.spills;
    Frames frames={.sealed=1,.method=LZ4_PAGE,.spills=buffer};
    unsigned char wire[SPILL_UNIT];
    memset(wire,0xA5,sizeof wire);
    t->wide=t->sealed=1;
    t->limit=LARGE_MAX;
    t->frames=&frames;
    t->io=(Storage){.fd=-1};
    unsigned id=56;
    for (unsigned i=0;i<SPILL_SECTORS;i++)
        assert(!spill_buffer_frame(t,buffer,id+i,wire,1));
    assert(spill_buffer_frame(t,buffer,id+SPILL_SECTORS,wire,1)==-1);
    assert(t->cause && !strcmp(t->cause,"PERSIST.IO"));
    assert(t->stats.frameWrites==0 && t->stats.bufferedSpills==SPILL_SECTORS);
    assert(spill_find(buffer,id)==0 && spill_find(buffer,id+SPILL_SECTORS)<0);
    Page output;
    memset(&output,0xA5,sizeof output);
    assert(read_page(t,id,&output)==-1 && t->stats.bufferedReads==1);
    expect_zero(&output,sizeof output);
    tree_abort(t);
    expect_zero(buffer,sizeof *buffer);
    t->frames=NULL;
    purge(t);
    puts("PASS RAM32 deferred spill failure cleanup and rollback");
}
static void frame_failures(void) {
    Tree *t=setup(GROUP);
    Frames frames={0};
    frames.method=LZ4_PAGE;
    frames.sealed=1;
#ifdef LP_FETCHED_GCM
    /* As in frames_open(), initialize the provider before testing failed I/O. */
    frames.cipher=EVP_CIPHER_fetch(NULL,"AES-256-GCM",NULL);
    assert(frames.cipher);
#endif
    t->sealed=1;
    t->frames=&frames;
    t->limit=32;
    t->io=(Storage){.fd=-1};
    Page *output=&entry(t,0)->page;
    memset(output,0xA5,sizeof *output);
    memset(frames.plain,0xA5,sizeof frames.plain);
    memset(frames.scratch,0xA5,sizeof frames.scratch);
    memset(frames.wire,0xA5,sizeof frames.wire);
    assert(load_slot(t,1)==-1);
    assert(!entry(t,0)->tag && cached(t,1)==-1 && cached(t,2)==-1);
    assert(t->cause && !strcmp(t->cause,"PERSIST.IO"));
    expect_zero(output,sizeof *output);
    expect_zero(frames.plain,sizeof frames.plain);
    expect_zero(frames.scratch,sizeof frames.scratch);
    expect_zero(frames.wire,sizeof frames.wire);
    /* Fail a root write on storage after preparing the frame. */
    unsigned slot=0;
    t->cause=NULL;
    memset(frames.scratch,0xA5,sizeof frames.scratch);
    assert(frame_write(t,&slot,output,NULL)==-1);
    assert(t->cause && !strcmp(t->cause,"PERSIST.IO"));
    expect_zero(frames.plain,sizeof frames.plain);
    expect_zero(frames.scratch,sizeof frames.scratch);
    expect_zero(frames.wire,sizeof frames.wire);
#ifdef LP_FETCHED_GCM
    EVP_CIPHER_free(frames.cipher);
#endif
    t->frames=NULL;
    purge(t);
    puts("PASS encrypted frame read and write failure cleanup");
}
int main(void) {
    frame_failures();
    pending_keys();
    spill_failures();
    for (unsigned pages=16;pages<=32;pages+=16) {
        Tree *t=setup(pages);
        /* The 64th storage read uses an ordinary CLOCK pass. */
        t->stats.reads=62;
        entry(t,5)->page.b[6]=0;
        entry(t,5)->recent=1;
        assert(load_slot(t,100)==5);
        assert(cached(t,2)==0 && cached(t,7)==-1 && cached(t,100)==5);
        assert(!tree_cache_limit(t,pages));
        purge(t);
        t=setup(pages);
        t->stats.reads=63;
        assert(load_slot(t,100)==0);
        purge(t);
        t=setup(pages);
        for (unsigned i=0;i<pages;i++) entry(t,i)->recent=1;
        t->stats.reads=64;
        assert(load_slot(t,100)==0);
        t->sealed=1;
        discard_cached_frame(t,3);
        assert(cached(t,3)==-1);
        const unsigned char *contents=(const unsigned char *)&entry(t,1)->page;
        for (size_t i=0;i<sizeof(Page);i++) assert(contents[i]==0);
        assert(cached(t,4)==2);
        assert(!memcmp(entry(t,2)->page.b+100,"branch-marker",13));
        discard_cached_frame(t,3);
        assert(cached(t,3)==-1);
        assert(load_slot(t,101)==1);
        purge(t);
        printf("PASS %u pages, branch preference, periodic CLOCK, all-branch progress and purge\n",pages);
    }
}
