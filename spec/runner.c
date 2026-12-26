#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include <stdio.h>
#ifdef LP_NATIVE
int luaopen_lp_native(lua_State *);
#else
int luaopen_lp_lmdb(lua_State *);
#endif
int main(int argc, char **argv) {
    lua_State *L=luaL_newstate();
    if (!L || argc<2) return 2;
    luaL_openlibs(L);
#ifdef LP_NATIVE
    luaL_requiref(L,"lp_native",luaopen_lp_native,0);
#else
    luaL_requiref(L,"lp_lmdb",luaopen_lp_lmdb,0);
#endif
    lua_pop(L,1);
    lua_newtable(L);
    for (int i=1;i<argc;i++) {
        lua_pushstring(L,argv[i]);
        lua_rawseti(L,-2,i-1);
    }
    lua_setglobal(L,"arg");
    int error=luaL_dofile(L,argv[1]);
    if (error) fprintf(stderr,"%s\n",lua_tostring(L,-1));
    lua_close(L);
    return error;
}
