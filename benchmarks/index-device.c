/* Encrypted stores use the 512-byte partition interface. Model a synchronous
 * read/modify/erase/program translation to 4 KiB NOR erase blocks below it. */
#include "tree.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <lua.h>
#include <lauxlib.h>

enum { SECTOR=512, BLOCK=4096, CAPACITY=16*1024*1024 };
static unsigned char media[CAPACITY];
static uint64_t programs,erases,flushes;
static int ready(void *ctx) { (void)ctx; return 0; }

static int read_media(void *ctx,uint32_t first,uint32_t count,void *dst) {
    (void)ctx;
    assert(first<=CAPACITY/SECTOR && count<=CAPACITY/SECTOR-first);
    memcpy(dst,media+first*SECTOR,count*SECTOR);
    return 0;
}

static int write_media(void *ctx,uint32_t first,uint32_t count,const void *src) {
    (void)ctx;
    assert(first<=CAPACITY/SECTOR && count<=CAPACITY/SECTOR-first);
    const unsigned char *data=src;
    size_t start=first*SECTOR,limit=start+count*SECTOR;
    while (start<limit) {
        unsigned char next[BLOCK];
        size_t base=start-start%BLOCK,offset=start-base;
        size_t length=limit-start < BLOCK-offset ? limit-start : BLOCK-offset;
        unsigned char *block=media+base;
        memcpy(next,block,BLOCK);
        memcpy(next+offset,data,length);
        /* An erased block can be programmed directly. For all other writes
         * this model charges an erase and programs the entire block. */
        for (size_t i=0;i<BLOCK;i++) {
            if (block[i]!=255) {
                memset(block,255,BLOCK);
                erases++;
                break;
            }
        }
        memcpy(block,next,BLOCK);
        programs++;
        data+=length;
        start+=length;
    }
    return 0;
}

static int flush_media(void *ctx) { (void)ctx; flushes++; return 0; }

static int device(lua_State *L) {
    const char *image=luaL_checkstring(L,1),*key=luaL_checkstring(L,2);
    int seed=lua_toboolean(L,3);
    LPDevice d={NULL,0,CAPACITY/SECTOR,SECTOR,ready,read_media,write_media,flush_media,NULL};
    if (seed) {
        memset(media,255,CAPACITY);
        Tree *t=tree_open_device(&d,1,"lz4",key);
        if (!t || tree_sync_close(&t)) return luaL_error(L,"create test partition");
    } else {
        FILE *f=fopen(image,"rb");
        if (!f) return luaL_error(L,"open test partition image");
        size_t count=fread(media,1,CAPACITY,f);
        if (fclose(f) || count!=CAPACITY) return luaL_error(L,"read test partition image");
    }
    lp_push_device(L,&d);
    return 1;
}

static int save(lua_State *L) {
    FILE *f=fopen(luaL_checkstring(L,1),"wb");
    if (!f) return luaL_error(L,"create test partition image");
    size_t count=fwrite(media,1,CAPACITY,f);
    if (fclose(f) || count!=CAPACITY) return luaL_error(L,"write test partition image");
    return 0;
}

static int stats(lua_State *L) {
    uint64_t values[]={programs,programs*BLOCK,erases,flushes};
    lua_createtable(L,4,0);
    for (int i=0;i<4;i++) {
        lua_pushinteger(L,(lua_Integer)values[i]);
        lua_rawseti(L,-2,i+1);
    }
    return 1;
}

void index_device_install(lua_State *L) {
    extern int luaopen_lp_native(lua_State *);
    static const luaL_Reg methods[]={{"device",device},{"save",save},{"stats",stats},{NULL,NULL}};
    luaL_requiref(L,"lp_native",luaopen_lp_native,0);
    lua_pop(L,1);
    luaL_newlib(L,methods);
    lua_setglobal(L,"nor");
}
