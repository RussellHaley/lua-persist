/* Exercise private codecs in this test translation unit only. */
#include "tree.c"
#include <assert.h>
#include <stdio.h>
static unsigned seed=413;
static unsigned next_random(void) {
    seed=1664525u*seed+1013904223u;
    return seed>>8;
}
/* Compare both spill trial orders against the same encrypted page.
 * The ordinary writer tries raw LZ4 first. A spill may prefer deltas
 * on ties, but must never allocate more sectors or change the data. */
static void spill_codecs(const char *path,const char *key) {
    Tree *t=tree_open_frames(path,"lz4",key);
    assert(t && t->wide && t->sealed && !tree_begin(t));
    assert(!prepare_large_spill(t,0));
    t->spillCount=1;
    unsigned modes=0;
    unsigned char dict[8][48];
    for (unsigned i=0;i<sizeof dict;i++) ((unsigned char *)dict)[i]=next_random();
    for (int kind=0;kind<3;kind++) {
        Page page={0};
        int n=HEAD;
        for (int i=0;i<72;i++) {
            unsigned char *x=page.b+n;
            put16(x,49);
            x[4]=i;
            if (!kind) memcpy(x+5,dict[0],48);
            else if (kind==1) memcpy(x+5,dict[next_random()%8],48);
            else for (int j=0;j<48;j++) x[5+j]=next_random()>>16;
            n+=size(x);
        }
        put16(page.b+4,n);
        unsigned units=0;
        for (int spill=0;spill<=1;spill++) {
            unsigned id=VIRTUAL;
            Page copy;
            assert(!emit_frame(t,&id,&page,NULL,spill));
            assert(!read_framed_page(t,id,&copy));
            assert(!memcmp(copy.b,page.b,PS));
            if (spill) {
                assert(copy.units<=units);
                modes|=1u<<t->frames->wire[10];
            }
            units=copy.units;
        }
    }
    assert(modes==7); /* raw, ordinary LZ4 and delta LZ4 */
    tree_abort(t);
    /* Simulate the rewrite threshold without relying on the cache's
     * eviction order. An equal key must retain its original edit order
     * even in a descending run. */
    assert(!tree_begin(t) && !prepare_large_spill(t,0));
    t->spillCount=1;
    t->stats.spillRewrites+=2*t->dirtyLimit;
    Item k={.n=11,.key={'z',1,2,3,17,18,'i',0,0,0,1}};
    KeyBatch zero={0};
    for (unsigned reverse=0;reverse<2;reverse++) {
        assert(t->large.reverse==(int)reverse);
        for (int i=0;i<KEY_BATCH;i++) assert(!tree_pair_change(t,&k,i%2));
        assert(t->large.batch.count==KEY_BATCH);
        assert(!tree_pair_change(t,&k,0));
        assert(t->large.batch.count==1);
        assert(tree_find(t,&k,0,0)==1);
        assert(!memcmp(&zero,&t->large.batch,sizeof zero));
        assert(!tree_pair_change(t,&k,1) && tree_find(t,&k,0,0)==0);
    }
    assert(!tree_pair_change(t,&k,0));
    /* Force a refused edit on the first read barrier. Catching that error
     * must never allow a partial key run to reach a durable root. */
    t->legacy=1;
    assert(tree_find(t,&k,0,0)<0);
    t->legacy=0;
    assert(t->large.batch.failed && !t->large.batch.count);
    assert(tree_commit(t)<0);
    tree_abort(t);
    assert(!memcmp(&zero,&t->large.batch,sizeof zero));
    assert(!tree_sync_close(&t));
}
int main(int argc,char **argv) {
    assert(argc==3);
    spill_codecs(argv[1],argv[2]);
    unsigned char guard[PS+2];
    memset(guard,42,sizeof guard);
    wipe(guard+1,PS);
    for (int i=1;i<=PS;i++) assert(!guard[i]);
    assert(guard[0]==42 && guard[PS+1]==42);
    unsigned char map[PS],raw[PS],delta[PS];
    for (unsigned pass=0;pass<1024;pass++) {
        unsigned first=first_data(pass%REGIONS)%REGION;
        unsigned high=0,best=0,run=0,actual,last;
        for (unsigned i=0;i<PS;i++) {
            if (pass<2) map[i]=pass?255:0;
            else if (pass%3==0) map[i]=(i<pass*3)?255:0;
            else if (pass%3==1) map[i]=next_random();
            else map[i]=next_random()%40?0:255;
        }
        for (unsigned i=first;i<REGION;i++) {
            if ((map[i/8]>>(i%8))&1) {high=i+1; run=0;}
            else if (++run>best) best=run;
        }
        map_summary(map,first,&last,&actual);
        assert(last==high && best==actual);
        memset(raw,0,HEAD);
        int n=HEAD;
        while (n+4<=PS) {
            int k=next_random()%257,v=pass%2?16:next_random()%513;
            /* Force every overlap width and both adjacent boundaries. */
            if (pass<11) { k=7+pass; v=0; }
            if (n+k+v+4>PS) break;
            put16(raw+n,k); put16(raw+n+2,v);
            for (int i=0;i<k+v;i++) raw[n+4+i]=next_random();
            n+=k+v+4;
        }
        assert(!delta_cells(raw,delta,n,0));
        for (int i=HEAD,prev=0;i<n;prev=i,i+=size(raw+i)) {
            for (int j=4;j<size(raw+i);j++) {
                unsigned char want=raw[i+j];
                if (prev && j<size(raw+prev)) want-=raw[prev+j];
                assert(want==delta[i+j]);
            }
        }
        assert(!delta_cells(delta,delta,n,1) && !memcmp(raw,delta,n));
    }
    puts("PASS sorted key runs, encrypted spill fallback, bounded wipe, 1024 map summaries and mixed-width delta encodings with in-place inverse");
}
