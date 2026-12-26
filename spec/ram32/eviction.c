/* White-box cache test. Synthetic slots only. No file, key or device. */
#include <assert.h>
#include <stdio.h>
#include "tree.c"
static Tree *setup(unsigned pages) {
    Tree *t=internal_take(NULL,LP_OWNER,sizeof(Tree));
    assert(t);
    t->allocator=internal_allocator;
    t->pages=t->ceiling=pages;
    t->blocks[0]=&t->base;
    if (pages>GROUP) t->blocks[1]=internal_take(NULL,LP_CACHE,sizeof(Block));
    for (unsigned i=0;i<pages;i++) {
        Page p={0};
        p.b[6]=1;
        memcpy(p.b+100,"branch-marker",13);
        assert(remember(t,i+2,&p)==(int)i);
    }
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
static void frame_failures(void) {
    Tree *t=setup(GROUP);
    Frames frames={0};
    frames.method=LZ4_PAGE;
    frames.sealed=1;
    t->sealed=1;
    t->frames=&frames;
    t->limit=32;
    t->io.fd=-1;
    Page output;
    memset(&output,0xA5,sizeof output);
    memset(frames.plain,0xA5,sizeof frames.plain);
    memset(frames.scratch,0xA5,sizeof frames.scratch);
    memset(frames.wire,0xA5,sizeof frames.wire);
    assert(load_slot(t,1,&output)==-1);
    assert(!strcmp(t->cause,"PERSIST.IO"));
    expect_zero(&output,sizeof output);
    expect_zero(frames.plain,sizeof frames.plain);
    expect_zero(frames.scratch,sizeof frames.scratch);
    expect_zero(frames.wire,sizeof frames.wire);
    /* Fail a root write on storage after preparing the frame. */
    unsigned slot=0;
    t->cause=NULL;
    memset(frames.scratch,0xA5,sizeof frames.scratch);
    assert(frame_write(t,&slot,&output,NULL)==-1);
    assert(!strcmp(t->cause,"PERSIST.IO"));
    expect_zero(frames.plain,sizeof frames.plain);
    expect_zero(frames.scratch,sizeof frames.scratch);
    expect_zero(frames.wire,sizeof frames.wire);
    t->frames=NULL;
    purge(t);
    puts("PASS encrypted frame read and write failure cleanup");
}
int main(void) {
    frame_failures();
    for (unsigned pages=16;pages<=32;pages+=16) {
        Tree *t=setup(pages);
        Page leaf={0};
        t->stats.reads=63;
        entry(t,5)->page.b[6]=0;
        entry(t,5)->recent=1;
        assert(remember(t,100,&leaf)==5);
        assert(cached(t,2)==0 && cached(t,7)==-1 && cached(t,100)==5);
        assert(!tree_cache_limit(t,pages));
        purge(t);
        t=setup(pages);
        t->stats.reads=64;
        assert(remember(t,100,&leaf)==0);
        purge(t);
        t=setup(pages);
        for (unsigned i=0;i<pages;i++) entry(t,i)->recent=1;
        t->stats.reads=65;
        assert(remember(t,100,&leaf)==0);
        t->sealed=1;
        discard_cached_frame(t,3);
        assert(cached(t,3)==-1);
        const unsigned char *contents=(const unsigned char *)&entry(t,1)->page;
        for (size_t i=0;i<sizeof(Page);i++) assert(contents[i]==0);
        assert(cached(t,4)==2);
        assert(!memcmp(entry(t,2)->page.b+100,"branch-marker",13));
        discard_cached_frame(t,3);
        assert(cached(t,3)==-1);
        assert(remember(t,101,&leaf)==1);
        purge(t);
        printf("PASS %u pages, branch preference, periodic CLOCK, all-branch progress and purge\n",pages);
    }
}
