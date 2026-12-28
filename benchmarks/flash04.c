/* Simulated NOR erase/program accounting. No wall-clock measurements. */
#include "tree.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

enum { UNIT=4096, SECTORS=512, GUARD=1, N=120, CHUNK=10 };
static unsigned char media[(SECTORS+2*GUARD)*UNIT];
typedef struct { unsigned reads,programs,erases,bytes; } Counts;
typedef struct { Counts sector[SECTORS]; unsigned flushes; } Device;
static int ready(void *ctx) { (void)ctx; return 0; }
static unsigned char *address(unsigned first,unsigned n) {
    assert(n && first>=GUARD && first+n<=GUARD+SECTORS);
    return media+first*UNIT;
}
static int read_media(void *ctx,uint32_t first,uint32_t n,void *dst) {
    Device *d=ctx;
    for (unsigned i=0;i<n;i++) d->sector[first-GUARD+i].reads++;
    memcpy(dst,address(first,n),n*UNIT);
    return 0;
}
static int erase_media(void *ctx,uint32_t sector) {
    Device *d=ctx;
    d->sector[sector-GUARD].erases++;
    memset(address(sector,1),255,UNIT);
    return 0;
}
static int program_media(void *ctx,uint32_t first,uint32_t n,const void *src) {
    Device *d=ctx;
    unsigned char *dst=address(first,n);
    const unsigned char *s=src;
    for (unsigned i=0;i<n*UNIT;i++) {
        assert(dst[i]==255);
        dst[i]=s[i];
    }
    for (unsigned i=0;i<n;i++) {
        Counts *c=&d->sector[first-GUARD+i];
        c->programs++;
        c->bytes+=UNIT;
    }
    return 0;
}
static int flush_media(void *ctx) { ((Device *)ctx)->flushes++; return 0; }
static Item item(int i,int updated) {
    Item r={.n=8,.m=256};
    char key[9];
    snprintf(key,sizeof key,"%08d",i);
    memcpy(r.key,key,8);
    memset(r.value,(i+(updated?71:0))%256,r.m);
    return r;
}
static void report(Device *d,const char *mode,const char *op,int commits,int detail) {
    unsigned reads=0,programs=0,erases=0,bytes=0;
    for (int i=0;i<SECTORS;i++) {
        Counts c=d->sector[i];
        reads+=c.reads; programs+=c.programs; erases+=c.erases; bytes+=c.bytes;
        if (detail && (c.reads || c.programs || c.erases))
            printf("sector,%s,%s,%d,%u,%u,%u,%u\n",mode,op,i,c.reads,c.programs,c.erases,c.bytes);
    }
    printf("summary,%s,%s,%d,%u,%u,%u,%u,%u\n",mode,op,commits,reads,programs,erases,bytes,d->flushes);
}
static void run(int progressive,int detail) {
    const char *mode=progressive?"chunked":"atomic";
    Device dev={0};
    LPDevice d={&dev,GUARD,SECTORS,UNIT,ready,read_media,program_media,flush_media,erase_media};
    memset(media,255,sizeof media);
    Tree *t=tree_open_device(&d,1,NULL,NULL);
    assert(t);
    TreeLimits limits=tree_limits(t);
    assert(limits.fixedMedia && limits.unitBytes==UNIT);
    /* Fixed media cannot be resized or assigned a file trim threshold. */
    assert(tree_limit(t,SECTORS*UNIT-UNIT,0)<0);
    assert(tree_limit(t,SECTORS*UNIT,1)<0);
    printf("capability,%s,fixed-media-resize,rejected\n",mode);
    printf("capability,%s,fixed-media-trim,rejected\n",mode);
    for (int update=0;update<2;update++) {
        memset(&dev,0,sizeof dev);
        int step=progressive?CHUNK:N,commits=0;
        for (int first=1;first<=N;first+=step) {
            assert(!tree_begin(t));
            for (int i=first;i<=N && i<first+step;i++) {
                Item r=item(i,update);
                assert(!tree_change(t,&r,0));
            }
            assert(!tree_commit(t));
            commits++;
        }
        report(&dev,mode,update?"update":"insert",commits,detail);
    }
    tree_close(t);
    t=tree_open_device(&d,0,NULL,NULL);
    assert(t && !tree_begin(t));
    for (int i=1;i<=N;i++) {
        Item r=item(i,1),expected=r;
        assert(tree_find(t,&r,0,0)==1 && r.m==expected.m && !memcmp(r.value,expected.value,r.m));
    }
    tree_abort(t);
    tree_close(t);
    for (int i=0;i<UNIT;i++) assert(media[i]==255 && media[(SECTORS+1)*UNIT+i]==255);
}
int main(int argc,char **argv) {
    (void)argv;
    run(0,argc>1);
    run(1,argc>1);
    return 0;
}
