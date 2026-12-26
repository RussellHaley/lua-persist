#include <stdio.h>
#include "lua.h"
#include "lauxlib.h"
void profile_enter(void) {}
void profile_leave(void) {}
static int emit(lua_State *L,const void *p,size_t n,void *ctx) {
    (void)L;
    return fwrite(p,1,n,ctx)!=n;
}
int main(int argc,char **argv) {
    lua_State *L=luaL_newstate();
    if (!L || argc!=2) return 1;
    int rc=luaL_loadfilex(L,argv[1],"t") || lua_dump(L,emit,stdout,1) || fflush(stdout);
    lua_close(L);
    return rc;
}
