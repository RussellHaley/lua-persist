/* Diagnostic transaction wrapper. The original allocator still owns every
 * byte. Always restore it before returning to Lua, including on errors. */
#include <lua.h>
#include <lauxlib.h>
typedef struct {
    lua_Alloc original;
    void *user;
    lua_Integer calls, growth;
} Counts;
static void *count(void *ctx,void *p,size_t old,size_t size) {
    Counts *c=(Counts *)ctx;
    size_t before=p ? old : 0;
    void *result=c->original(c->user,p,old,size);
    if(result && size>before) {
        c->calls++;
        c->growth+=(lua_Integer)(size-before);
    }
    return result;
}
int lp_measure_allocations(lua_State *L) {
    luaL_checktype(L,1,LUA_TFUNCTION);
    lua_settop(L,1);
    Counts c={0};
    c.original=lua_getallocf(L,&c.user);
    lua_setallocf(L,count,&c);
    int rc=lua_pcall(L,0,2,0);
    lua_setallocf(L,c.original,c.user);
    lua_pushboolean(L,rc==LUA_OK);
    lua_insert(L,1);
    if(rc!=LUA_OK) lua_pushnil(L);
    lua_pushinteger(L,c.calls);
    lua_pushinteger(L,c.growth);
    return 5;
}
