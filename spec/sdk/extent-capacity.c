/* Exercise the allocator's capacity retry with authenticated maps and real
 * root publication. Access the private allocator to fill the uncommitted
 * map without depending on the compressor or eviction order. */
#include "../../native/tree.c"
#include <assert.h>
#include <stdio.h>

static void put_value(Tree *t,unsigned char value) {
    Item row={.key={1},.value={value},.n=1,.m=1};
    assert(!tree_change(t,&row,0));
}

static void check_value(Tree *t,unsigned char value) {
    Item row={.key={1},.n=1};
    assert(tree_find(t,&row,0,0)==1 && row.m==1 && row.value[0]==value);
}

static void check_roots(Tree *t,unsigned seq,unsigned char value,unsigned char prior) {
    assert(t->seq==seq);
    check_value(t,value);
    unsigned root=t->root;
    t->seq--;
    t->root=t->work=get32(current_dir(t)+4);
    check_value(t,prior);
    t->seq=seq;
    t->root=t->work=root;
}

static void fill_with_retired_extents(Tree *t) {
    enum { CAP=80 };
    unsigned extents[CAP],count=0;
    assert(!tree_limit(t,CAP*SECTOR,0));
    assert(!tree_begin(t));
    assert(!prepare_large_spill(t,0));
    t->spillCount=1;

    /* These reservations have no logical references. They take up the
     * remaining sectors until the allocator can stage their retirements. */
    int id;
    while ((id=find_extent(t,1))>0) {
        assert(count<CAP);
        extents[count++]=id;
    }
    assert(id==0 && count>0);
    assert(!stage_maps(t,directory(t,t->seq+1),0));
    for (unsigned i=0;i<count;i++) assert(!record_removed_extent(t,(extents[i]<<4)|1));
    assert(!t->large.count && t->large.removedCount==count);
    assert(find_extent(t,1)==0);
}

int main(int argc,char **argv) {
    assert(argc==4);
    Tree *t=tree_open_frames(argv[1],"lz4",argv[2]);
    assert(t);
    const char *phase=argv[3];
    if (!strcmp(phase,"prepare")) {
        for (unsigned char value=1;value<=2;value++) {
            assert(!tree_begin(t));
            put_value(t,value);
            assert(!tree_commit(t));
        }
        check_roots(t,2,2,1);
    } else if (!strcmp(phase,"edit")) {
        check_roots(t,2,2,1);
        fill_with_retired_extents(t);
        put_value(t,3);
        assert(!tree_commit(t));
        check_roots(t,3,3,2);
    } else if (!strcmp(phase,"original")) {
        check_roots(t,2,2,1);
    } else {
        assert(!strcmp(phase,"published"));
        check_roots(t,3,3,2);
    }
    assert(!tree_sync_close(&t));
    printf("PASS LPS3 capacity retry %s\n",phase);
}
