#include "tree.h"
#include <assert.h>
#include <limits.h>
#include <string.h>
#include <stdio.h>
int main(int argc,char **argv) {
    assert(argc==3);
    Tree *t=tree_open_frames(argv[1],"lz4",argv[2]);
    assert(t && !tree_begin(t));
    assert(tree_sync_close(NULL)==LP_CLOSE_BUSY);
    assert(tree_sync_close(&t)==LP_CLOSE_BUSY && t);
    Item a={.n=256,.m=1728};
    memset(a.value,42,sizeof a.value);
    assert(!tree_change(t,&a,0));
    assert(tree_sync_close(&t)==LP_CLOSE_BUSY && t);
    int bad[]={INT_MIN,-1,257,INT_MAX};
    for (int i=0;i<4;i++) {
        Item b=a;
        b.n=bad[i];
        TreeCursor c={0};
        assert(tree_change(t,&b,0)<0 && tree_change(t,&b,1)<0 && tree_find(t,&b,0,0)<0 && tree_next(t,&c,&b,0)<0);
        assert(!strcmp(tree_cause(t,""),"PERSIST.KEY_LIMIT"));
        b.n=256; b.m=i==2?1729:bad[i];
        assert(tree_change(t,&b,0)<0 && !strcmp(tree_cause(t,""),"PERSIST.VALUE_LIMIT"));
    }
    assert(tree_change(t,NULL,1)<0 && tree_change(NULL,&a,0)<0 && tree_change(t,&a,2)<0);
    assert(tree_find(t,NULL,0,0)<0 && tree_find(t,&a,2,0)<0 && tree_find(t,&a,0,1)<0);
    assert(!tree_commit(t) && !tree_begin(t));
    assert(tree_find(t,&a,0,0)==1 && a.m==1728 && a.value[1727]==42);
    TreeCursor c={0};
    assert(tree_next(t,NULL,&a,0)<0 && tree_next(t,&c,NULL,0)<0 && tree_next(t,&c,&a,2)<0);
    assert(tree_next(t,&c,&a,0)==1);
    TreeCursor tmp=c;
    tmp.depth=11; assert(tree_next(t,&tmp,&a,0)<0);
    tmp=c; tmp.offset[0]++; assert(tree_next(t,&tmp,&a,0)<0);
    tmp.offset[0]=65535; assert(tree_next(t,&tmp,&a,1)<0);
    a.n=-1; assert(tree_next(t,&c,&a,0)==0);
    a.n=256; a.m=-1;
    assert(!tree_change(t,&a,1));
    tree_abort(t);
    assert(tree_sync_close(&t)==0 && !t);
    assert(tree_sync_close(&t)==LP_CLOSE_BUSY);
    t=tree_open_frames(argv[1],"lz4",argv[2]);
    assert(t && !tree_begin(t) && tree_find(t,&a,0,0)==1 && a.value[1727]==42);
    tree_close(t);
    puts("PASS native bounds, cursors, invalid flags, rollback and reopen");
}
