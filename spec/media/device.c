#include "tree.h"
#include <assert.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef WITH_LUA
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
extern int luaopen_lp_native(lua_State *);
#endif
enum { CAP=1024*1024, GUARD=4096 };
static unsigned char media[CAP+2*GUARD];
typedef struct { unsigned unit,reads,writes,flushes,fail,erases; int removed,nor; } Media;
static int ready(void *ctx) { return ((Media *)ctx)->removed; }
static unsigned char *at(Media *m,unsigned first,unsigned count) {
    assert(first>=GUARD/m->unit && first+count<=(CAP+GUARD)/m->unit && count);
    return media+first*m->unit;
}
static int rd(void *ctx,uint32_t first,uint32_t count,void *p) {
    Media *m=ctx; m->reads++;
    memcpy(p,at(m,first,count),count*m->unit);
    return 0;
}
static int erase(void *ctx,uint32_t first) {
    Media *m=ctx; m->erases++;
    memset(at(m,first,1),255,m->unit);
    return 0;
}
static int wr(void *ctx,uint32_t first,uint32_t count,const void *p) {
    Media *m=ctx; m->writes++;
    unsigned char *dst=at(m,first,count);
    if (m->nor) for (unsigned i=0;i<count*m->unit;i++) assert(dst[i]==255);
    memcpy(dst,p,count*m->unit);
    return 0;
}
static int flush(void *ctx) {
    Media *m=ctx;
    return ++m->flushes==m->fail?-1:0;
}
static void test(unsigned unit,int nor,const char *codec,const char *key) {
    Media m={.unit=unit,.nor=nor};
    LPDevice d={&m,GUARD/unit,CAP/unit,unit,ready,rd,wr,flush,nor?erase:NULL};
    memset(media,255,sizeof media);
    assert(!tree_open_device(&d,0,codec,key) && !m.writes);
    media[CAP]=17;
    assert(!tree_open_device(&d,1,codec,key) && !m.writes);
    media[CAP]=255;
    Tree *t=tree_open_device(&d,1,codec,key);
    assert(t && tree_limit(t,CAP,0)==0 && tree_limit(t,CAP,1)!=0);
    Item r={.n=1,.m=650};
    for (int i=1;i<=70;i++) {
        r.key[0]=i; memset(r.value,i,r.m);
        assert(!tree_begin(t) && !tree_change(t,&r,0) && !tree_commit(t));
    }
    assert(!tree_begin(t));
    for (int i=1;i<65;i++) { r.key[0]=i; assert(!tree_change(t,&r,1)); }
    assert(!tree_commit(t));
    int rc=1;
    for (int i=0;i<100 && rc==1;i++) rc=tree_compact(t,3);
    Space s;
    assert(!rc && !tree_space(t,&s) && s.fixedMedia && !s.trims && s.fileBytes==CAP);
    tree_close(t);
    assert(!tree_open_device(&d,1,codec,key));
    t=tree_open_device(&d,0,codec,key);
    assert(t && !tree_begin(t));
    for (int i=1;i<=70;i++) {
        r.key[0]=i;
        assert(tree_find(t,&r,0,0)==(i>=65));
        if (i>=65) assert(r.value[649]==i);
    }
    m.fail=m.flushes+1;
    assert(!tree_change(t,&r,1) && tree_commit(t)==-1);
    tree_abort(t); tree_close(t);
    t=tree_open_device(&d,0,codec,key);
    assert(t && !tree_begin(t) && tree_find(t,&r,0,0)==1);
    m.removed=1;
    assert(tree_begin(t)<0);
    m.removed=0;
    assert(tree_begin(t)<0);
    tree_close(t);
    if (!key) {
        /* Generation parity comes from the logical root index stored in
         * the descriptor. Simulate a torn slot by destroying only slot 0. */
        memset(media+GUARD,0,unit);
        t=tree_open_device(&d,0,codec,key);
        assert(t && !tree_begin(t) && tree_find(t,&r,0,0)==1);
        tree_close(t);
    }
    assert(!nor || m.erases==m.writes);
    for (int i=0;i<GUARD;i++) assert(media[i]==255 && media[CAP+GUARD+i]==255);
    printf("PASS device unit=%u NOR=%d %s sealed=%d\n",unit,nor,codec?codec:"classic",!!key);
}
int main(int argc,char **argv) {
    test(512,0,NULL,NULL); test(4096,0,NULL,NULL); test(4096,1,NULL,NULL);
#ifdef LP_FRAMES
    test(512,0,"pack",NULL); test(512,0,"lz4",NULL);
    assert(argc==2); test(512,0,"lz4",argv[1]);
#else
    (void)argc;(void)argv;
#endif
#ifdef WITH_LUA
    Media m={.unit=512};
    LPDevice d={&m,8,CAP/512,512,ready,rd,wr,flush,NULL};
    memset(media,0,sizeof media);
    Tree *t=tree_open_device(&d,1,"lz4",NULL); assert(t); tree_close(t);
    lua_State *L=luaL_newstate(); assert(L); luaL_openlibs(L);
    luaL_requiref(L,"lp_native",luaopen_lp_native,0); lua_pop(L,1);
    lp_push_device(L,&d); lua_setglobal(L,"partition");
    if (luaL_dofile(L,"spec/media/device.lua")) {fprintf(stderr,"%s\n",lua_tostring(L,-1));return 1;}
    lua_close(L);
#endif
    return 0;
}
