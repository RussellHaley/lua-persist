/* Use the existing guarded sector fixture with LPS3 provisioning. */
#define main legacy_device_test
#include "../media/device.c"
#undef main
int main(int argc,char **argv) {
    assert(argc==2);
    Media m={.unit=512};
    LPDevice d={&m,8,CAP/512,512,ready,rd,wr,flush,NULL};
    memset(media,255,sizeof media);
    const char *err=NULL;
    assert(!tree_open_large(NULL,&d,0,"lz4",argv[1],NULL,&err));
    Tree *t=tree_open_large(NULL,&d,1,"lz4",argv[1],NULL,&err);
    assert(t && tree_limits(t).limitBytes==CAP);
    Item r={.n=1,.m=650};
    for (int i=1;i<=95;i++) {
        r.key[0]=i;
        memset(r.value,i,r.m);
        assert(!tree_begin(t) && !tree_change(t,&r,0) && !tree_commit(t));
    }
    tree_close(t);
    assert(!tree_open_large(NULL,&d,1,"lz4",argv[1],NULL,&err));
    for (unsigned fail=1;fail<=2;fail++) {
        t=tree_open_large(NULL,&d,0,"lz4",argv[1],NULL,&err);
        assert(t && !tree_begin(t));
        for (int i=1;i<=95;i++) {
            r.key[0]=i;
            assert(tree_find(t,&r,0,0)==1 && r.value[649]==i);
        }
        m.fail=m.flushes+fail;
        assert(!tree_change(t,&r,1) && tree_commit(t)==-(int)fail);
        tree_abort(t);
        tree_close(t);
    }
    t=tree_open_large(NULL,&d,0,"lz4",argv[1],NULL,&err);
    assert(t && !tree_begin(t) && tree_find(t,&r,0,0)==0);
    tree_close(t);
    for (int i=0;i<GUARD;i++) assert(media[i]==255 && media[CAP+GUARD+i]==255);
    puts("PASS encrypted large partition provisioning, guard sectors, both flush failures and reopen");
    return 0;
}
