#include <stdio.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include "sqlite3.h"
int luaopen_lp_native(lua_State *);
int main(int argc, char **argv) {
    if (argc<2) return 2;
    lua_State *L=luaL_newstate();
    if (!L) return 1;
    luaL_openlibs(L);
#if LUA_VERSION_NUM == 504
    /* This NuttX probe owns its private VM. Never retune a caller's VM. */
    lua_gc(L,LUA_GCGEN,0,0);
#endif
    luaL_requiref(L,"lp_native",luaopen_lp_native,0);
    lua_pop(L,1);
    lua_newtable(L);
    for (int i=1;i<argc;i++) {
        lua_pushstring(L,argv[i]);
        lua_rawseti(L,-2,i-1);
    }
    lua_setglobal(L,"arg");
    int rc=luaL_dofile(L,argv[1]);
    if (rc) fprintf(stderr,"LP ERROR %s\n",lua_tostring(L,-1));
    lua_close(L);
    sqlite3_shutdown();
    return rc;
}
