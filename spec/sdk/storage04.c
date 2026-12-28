/* Differential storage test. Synthetic keys include maximal separators.
 * A fresh file for each mode is required. */
#include "tree.h"
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <assert.h>
enum { N=811 };
static unsigned state=1;
static unsigned pick(unsigned n) { state=state*1664525+1013904223; return (state>>4)%n; }
static Item record(unsigned id,unsigned v) {
    Item x={0};
    x.n=id%3==0?256:(id%3==1?5:24);
    memset(x.key,0x7a,x.n);
    x.key[0]=id>>8; x.key[1]=id;
    x.m=v%9==0?1728:(v%11==0?0:(int)(v%901));
    for (int j=0;j<x.m;j++) x.value[j]=(v+id+79*j)^(v>>8);
    return x;
}
static void check(Tree *t,unsigned *rows,int id,int dir,int strict){
    Item x=record(id,0);
    int k=id;
    if(strict) k+=dir;
    while (dir && k>=0 && k<N && !rows[k]) k+=dir;
    int found=k>=0 && k<N && rows[k];
    int got=tree_find(t,&x,dir,strict);
    assert(got==found);
    if(found) {
        Item y=record(k,rows[k]);
        assert(x.n==y.n && x.m==y.m && !memcmp(x.key,y.key,x.n) && !memcmp(x.value,y.value,x.m));
    }
}
int main(int argc,char **argv){
    assert(argc==4);
    unsigned rows[N]={0},before[N];
    for (int trial=0;trial<9;trial++){
        Tree *t=argv[2][0]=='c'?tree_open(argv[1],0):tree_open_frames(argv[1],"lz4",argv[3]);
        assert(t && !tree_dirty_limit(t,trial%2?16:32));
        tree_merge(t,1);
        assert(!tree_begin(t));
        for(int i=0;i<N;i++) check(t,rows,i,0,0);
        memcpy(before,rows,sizeof rows);
        for(int j=0;j<1200;j++){
            int k=pick(N),del=rows[k] && (trial==5||pick(4)==0);
            unsigned v=pick(4096)+1;
            Item x=record(k,v);
            assert(tree_change(t,&x,del)==0);
            rows[k]=del?0:v;
            check(t,rows,k,0,0);
            int dir=pick(2)?1:-1;
            check(t,rows,k,dir,1);
            check(t,rows,pick(N),-dir,0);
        }
        /* Same-length overwrites and strict continuation across dirty
         * leaves. Preserve all three length divisors used by record(). */
        Item scan={0};
        for (int k=0;k<N;k++) if (rows[k]) {
            assert(tree_find(t,&scan,1,scan.n!=0)==1);
            Item expected=record(k,rows[k]);
            assert(scan.n==expected.n && scan.m==expected.m);
            assert(!memcmp(scan.key,expected.key,scan.n) && !memcmp(scan.value,expected.value,scan.m));
            rows[k]+=9u*11u*901u;
            Item updated=record(k,rows[k]);
            assert(updated.m==scan.m && !tree_change(t,&updated,0));
        }
        assert(tree_find(t,&scan,1,1)==0);
        for (int k=0;k<N;k++) check(t,rows,k,0,0);
        if(trial%3==1 || trial==8) {tree_abort(t);memcpy(rows,before,sizeof rows);}
        else assert(!tree_commit(t));
        assert(!tree_sync_close(&t));
    }
    puts("PASS randomized maximum-length keys, split/merge, neighbor and exact reads, rollback and reopen");
}
