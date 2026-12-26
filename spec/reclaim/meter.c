#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <assert.h>
#include <string.h>
#include <stdio.h>
#include <lua.h>
typedef union { max_align_t align; size_t size; } Header;
static size_t live,peak,traffic;
static void *take(size_t n) {
    Header *p=malloc(sizeof *p+n);
    if (!p) return NULL;
    p->size=n;
    live+=n; traffic+=n;
    if (live>peak) peak=live;
    return p+1;
}
static void *zero(size_t n,size_t size) {
    void *p=take(n*size);
    if (p) memset(p,0,n*size);
    return p;
}
static void drop(void *p) {
    if (!p) return;
    Header *h=(Header *)p-1;
    live-=h->size;
    free(h);
}
int tree_sample(lua_State *L) {
    lua_pushinteger(L,live);
    lua_pushinteger(L,peak);
    lua_pushinteger(L,traffic);
    peak=live; traffic=0;
    return 3;
}
#define malloc take
#define calloc zero
#define free drop
#include "tree.c"
