#include "meter.h"
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
static size_t live,peak;
static void *track(void *ud,void *p,size_t old,size_t n) {
    (void)ud;
    size_t prior=p?old:0;
    if(!n) { live-=prior; free(p); return NULL; }
    void *result=realloc(p,n);
    if(result) { live=live-prior+n; if(live>peak) peak=live; }
    return result;
}
static int clock_ns(lua_State *L) { lua_pushinteger(L,stamp()); return 1; }
static int record(lua_State *L) {
    int i=luaL_checkinteger(L,1);
    assert(i>0 && i<=50000);
    samples[i-1]=luaL_checkinteger(L,2);
    return 0;
}
static int finish(lua_State *L) {
    report(luaL_checkstring(L,1),luaL_checkinteger(L,2)); return 0;
}
static int usage(lua_State *L) {
    memory(peak,luaL_checkinteger(L,1),luaL_checkinteger(L,2)); return 0;
}
#ifdef LP_INDEX_NOR
void index_device_install(lua_State *L);
#endif
int main(int argc,char **argv) {
#if LUA_VERSION_NUM >= 505
    lua_State *L=lua_newstate(track,NULL,1234567);
#else
    lua_State *L=lua_newstate(track,NULL);
#endif
    assert(L);
    luaL_openlibs(L);
#ifdef LP_INDEX_NOR
    index_device_install(L);
#endif
    lua_register(L,"clock_ns",clock_ns);
    lua_register(L,"record_time",record);
    lua_register(L,"finish_time",finish);
    lua_register(L,"usage",usage);
    lua_newtable(L);
    for(int i=1;i<argc;i++){lua_pushstring(L,argv[i]);lua_rawseti(L,-2,i-1);}
    lua_setglobal(L,"arg");
    int rc=luaL_dofile(L,argv[1]);
    if(rc) fprintf(stderr,"%s\n",lua_tostring(L,-1));
    lua_close(L);
    assert(!live);
    return rc?1:0;
}
