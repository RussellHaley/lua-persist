#define main media_fixture_main
#include "../media/device.c"
#undef main
int main(int argc,char **argv) {
    assert(argc==3);
    Media m={.unit=512};
    LPDevice d={&m,8,CAP/512,512,ready,rd,wr,flush,NULL};
    Item item={.n=1,.m=800};
#ifdef SEED
    memset(media,255,sizeof media);
    Tree *t=tree_open_device(&d,1,"lz4",argv[1]);
    assert(t);
    for (int i=1;i<=160;i++) {
        item.key[0]=i;
        memset(item.value,i,item.m);
        assert(!tree_begin(t) && !tree_change(t,&item,0) && !tree_commit(t));
    }
    tree_close(t);
    FILE *f=fopen(argv[2],"wb");
    assert(f && fwrite(media,sizeof media,1,f)==1 && !fclose(f));
#else
    FILE *f=fopen(argv[2],"rb");
    assert(f && fread(media,sizeof media,1,f)==1 && !fclose(f));
    assert(!tree_open_device(&d,0,"lz4",argv[1]));
    const char *err=NULL;
    Tree *t=tree_open_legacy(NULL,&d,"lz4",argv[1],NULL,&err);
    assert(t && !tree_begin(t));
    for (int i=1;i<=160;i++) {
        item.key[0]=i;
        assert(tree_find(t,&item,0,0)==1 && item.m==800 && item.value[799]==i);
    }
    assert(tree_change(t,&item,1)<0 && tree_commit(t)<0 && tree_compact(t,8)<0);
    tree_close(t);
    assert(!m.writes && !m.flushes && !m.erases);
    puts("PASS LPB2 migration reader, 160 values, no source writes");
#endif
    return 0;
}
