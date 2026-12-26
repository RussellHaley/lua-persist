#include <libproc.h>
#include "vault.h"
#include <lua.h>
#include <lauxlib.h>
#include <openssl/crypto.h>
#include <sys/stat.h>
#include <sys/resource.h>
#include <unistd.h>
#include <fcntl.h>
#include "record_protection.h"
static int dispose(lua_State *L) {
    phone_record_key **lease=lua_touserdata(L,1);
    if (*lease) phone_records_release(*lease);
    *lease=NULL;
    return 0;
}
bool management_required(void){return false;}
void phone_totp_clear(void *p,size_t n){OPENSSL_cleanse(p,n);}
bool phone_vault_mac_key(enum phone_vault_domain d,const char *id,enum phone_vault_mode m,
                         enum phone_vault_mode *mode,uint8_t key[32]){
    (void)d;(void)id;(void)m;(void)mode;(void)key;return false;
}
static int install(lua_State *L){
    const char *p=luaL_checkstring(L,1);
    int fd=open(p,O_CREAT|O_EXCL|O_WRONLY,0600);
    if(fd<0)return luaL_error(L,"fixture requires fresh path");
    close(fd);
    /* One isolated test VM per fixture. Anchor the lease through lua_close. */
    phone_record_key **lease=lua_newuserdatauv(L,sizeof *lease,0);
    *lease=NULL;
    luaL_newmetatable(L,"lp.test.lease");
    lua_pushcfunction(L,dispose); lua_setfield(L,-2,"__gc");
    lua_setmetatable(L,-2);
    luaL_ref(L,LUA_REGISTRYINDEX);
    *lease=phone_records_acquire(p,true,true,NULL);
    if (!*lease) return luaL_error(L,"test vault unavailable");
    phone_records_push(L,*lease);
    return 1;
}
static int disk(lua_State *L) {
    struct stat st;
    if(stat(luaL_checkstring(L,1),&st))return luaL_error(L,"fixture stat");
    lua_pushinteger(L,st.st_size);
#ifdef __APPLE__
    struct rusage_info_v4 ru;
    if(!proc_pid_rusage(getpid(),RUSAGE_INFO_V4,(rusage_info_t *)&ru)){
        lua_pushinteger(L,ru.ri_diskio_byteswritten);return 2;
    }
#endif
    lua_pushinteger(L,-1);return 2;
}
int luaopen_fixture(lua_State *L){
    lua_register(L,"storage_stats",disk);
    lua_pushcfunction(L,install);return 1;
}
