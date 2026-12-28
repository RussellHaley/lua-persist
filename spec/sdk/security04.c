/* Standalone host fixture only. The production module has no pool probes. */
#include <stdio.h>
#include <stdlib.h>
#include <lualib.h>
#include "../handoff/fixture.c"

unsigned long lp_sql_bytes,lp_sql_syncs;
extern int ram_matches(int);
extern int ram_empty(void);

static int marker(lua_State *L) {
    lua_pushinteger(L,ram_matches(luaL_checkinteger(L,1)));
    return 1;
}
static int empty(lua_State *L) {
    lua_pushboolean(L,ram_empty());
    return 1;
}

int main(int argc,char **argv) {
    if (argc<3 || !getenv("LP_TEST_FD")) return 2;
    lua_State *L=luaL_newstate();
    if (!L) return 2;
    luaL_openlibs(L);
    luaL_requiref(L,"lp_native",luaopen_lp_native,0);
    lua_pushcfunction(L,marker); lua_setfield(L,-2,"marker");
    lua_pushcfunction(L,empty); lua_setfield(L,-2,"empty");
    lua_pop(L,1);
    luaL_requiref(L,"lab",luaopen_lab,0);
    lua_pop(L,1);
    lua_createtable(L,argc-2,1);
    for (int i=1;i<argc;i++) {
        lua_pushstring(L,argv[i]);
        lua_rawseti(L,-2,i-1);
    }
    lua_setglobal(L,"arg");
    int rc=luaL_dofile(L,argv[1]);
    if (rc) fprintf(stderr,"%s\n",lua_tostring(L,-1));
    lua_close(L);
    return rc?1:0;
}
