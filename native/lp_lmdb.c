/* Minimal single-owner Lua 5.4+ binding for the LuaPersist provider contract. */
#include <lua.h>
#include <lauxlib.h>
#include <lmdb.h>
#include <string.h>
#include <stdint.h>
#include <sys/stat.h>
#include <errno.h>
#define ENV "lp.env"
#define TX "lp.tx"
typedef struct { MDB_env *env; int busy; } Env;
typedef struct { Env *owner; MDB_txn *txn; MDB_dbi db; } Tx;

static void check(lua_State *L,int rc) {
    if (!rc) return;
    if (rc==MDB_MAP_FULL || rc==MDB_TXN_FULL || rc==ENOSPC || rc==EDQUOT)
        luaL_error(L,"PERSIST.CAPACITY");
    if (rc==MDB_READERS_FULL || rc==EBUSY || rc==EAGAIN)
        luaL_error(L,"PERSIST.BUSY");
    luaL_error(L,"PERSIST.IO");
}
static MDB_val arg(lua_State *L,int i) {
    MDB_val v;
    v.mv_data=(void *)luaL_checklstring(L,i,&v.mv_size);
    return v;
}
static Tx *live(lua_State *L,int i) {
    Tx *t=luaL_checkudata(L,i,TX);
    luaL_argcheck(L,t->txn!=NULL,i,"transaction closed");
    return t;
}
static int open_env(lua_State *L) {
    const char *path=luaL_checkstring(L,1);
    lua_Integer ceiling=0;
    if (lua_istable(L,2)) {
        lua_getfield(L,2,"mapBytes");
        if (!lua_isnil(L,-1)) {
            ceiling=lua_tointeger(L,-1);
            if (!lua_isinteger(L,-1) || ceiling<65536 || ceiling%4096 ||
                    (uint64_t)ceiling>SIZE_MAX)
                return luaL_error(L,"PERSIST.MAP_LIMIT");
            struct stat st;
            if (!stat(path,&st) && st.st_size>ceiling)
                return luaL_error(L,"PERSIST.MAP_LIMIT");
        }
        lua_pop(L,1);
    }
    Env *e=lua_newuserdatauv(L,sizeof *e,0);
    *e=(Env){0};
    luaL_setmetatable(L,ENV);
    check(L,mdb_env_create(&e->env));
    int rc=ceiling?mdb_env_set_mapsize(e->env,(size_t)ceiling):0;
    if (!rc) rc=mdb_env_open(e->env,path,MDB_NOSUBDIR|MDB_NOTLS,0600);
    MDB_envinfo info;
    if (!rc) rc=mdb_env_info(e->env,&info);
    if (rc || (ceiling && info.me_mapsize!=(size_t)ceiling)) {
        mdb_env_close(e->env); e->env=NULL;
        if (rc) check(L,rc);
        return luaL_error(L,"PERSIST.MAP_LIMIT");
    }
    return 1;
}
static int capacity(lua_State *L) {
    Env *e=luaL_checkudata(L,1,ENV);
    if (!e->env || e->busy) return luaL_error(L,"PERSIST.BUSY");
    MDB_envinfo info;
    MDB_stat stats;
    check(L,mdb_env_info(e->env,&info));
    check(L,mdb_env_stat(e->env,&stats));
    size_t end=(info.me_last_pgno+1)*stats.ms_psize;
    lua_newtable(L);
    lua_pushinteger(L,info.me_mapsize); lua_setfield(L,-2,"mapBytes");
    lua_pushinteger(L,stats.ms_psize); lua_setfield(L,-2,"pageBytes");
    lua_pushinteger(L,end); lua_setfield(L,-2,"highWaterBytes");
    lua_pushinteger(L,end<info.me_mapsize?info.me_mapsize-end:0); lua_setfield(L,-2,"tailBytes");
    return 1;
}
static int close_env(lua_State *L) {
    Env *e=luaL_checkudata(L,1,ENV);
    luaL_argcheck(L,!e->busy,1,"busy");
    if (e->env) mdb_env_close(e->env);
    e->env=NULL;
    return 0;
}
static int begin(lua_State *L) {
    Env *e=luaL_checkudata(L,1,ENV);
    luaL_argcheck(L,e->env && !e->busy,1,"closed or busy");
    int write=lua_toboolean(L,2);
    Tx *t=lua_newuserdatauv(L,sizeof *t,1);
    *t=(Tx){.owner=e};
    luaL_setmetatable(L,TX);
    lua_pushvalue(L,1);
    lua_setiuservalue(L,-2,1);
    check(L,mdb_txn_begin(e->env,NULL,write?0:MDB_RDONLY,&t->txn));
    e->busy=1;
    int rc=mdb_dbi_open(t->txn,NULL,0,&t->db);
    if (rc) { mdb_txn_abort(t->txn); t->txn=NULL; e->busy=0; check(L,rc); }
    return 1;
}
static int finish(lua_State *L,int commit) {
    Tx *t=luaL_checkudata(L,1,TX);
    if (t->txn) {
        int rc=0;
        if (commit) rc=mdb_txn_commit(t->txn);
        else mdb_txn_abort(t->txn);
        t->txn=NULL;
        t->owner->busy=0;
        check(L,rc);
    }
    return 0;
}
static int cancel(lua_State *L) { return finish(L,0); }
static int commit(lua_State *L) { live(L,1); return finish(L,1); }
static int get(lua_State *L) {
    Tx *t=live(L,1);
    MDB_val k=arg(L,2),v;
    int rc=mdb_get(t->txn,t->db,&k,&v);
    if (rc==MDB_NOTFOUND) return 0;
    check(L,rc);
    lua_pushlstring(L,v.mv_data,v.mv_size);
    return 1;
}
static int put(lua_State *L) {
    Tx *t=live(L,1);
    MDB_val k=arg(L,2),v=arg(L,3);
    check(L,mdb_put(t->txn,t->db,&k,&v,0));
    return 0;
}
static int del(lua_State *L) {
    Tx *t=live(L,1);
    MDB_val k=arg(L,2);
    int rc=mdb_del(t->txn,t->db,&k,NULL);
    if (rc!=MDB_NOTFOUND) check(L,rc);
    return 0;
}
/* One lower/upper-bound operation. Never retain cursor or mapped bytes. */
static int seek_key(lua_State *L) {
    Tx *t=live(L,1);
    MDB_val wanted=arg(L,2),k=wanted,v;
    int rev=lua_toboolean(L,3),strict=lua_toboolean(L,4);
    MDB_cursor *c;
    check(L,mdb_cursor_open(t->txn,t->db,&c));
    int rc=mdb_cursor_get(c,&k,&v,MDB_SET_RANGE);
    if (rev && rc==MDB_NOTFOUND) rc=mdb_cursor_get(c,&k,&v,MDB_LAST);
    else if (!rc) {
        int equal=k.mv_size==wanted.mv_size && !memcmp(k.mv_data,wanted.mv_data,k.mv_size);
        if (rev && (!equal || strict)) rc=mdb_cursor_get(c,&k,&v,MDB_PREV);
        else if (!rev && equal && strict) rc=mdb_cursor_get(c,&k,&v,MDB_NEXT);
    }
    mdb_cursor_close(c);
    if (rc==MDB_NOTFOUND) return 0;
    check(L,rc);
    lua_pushlstring(L,k.mv_data,k.mv_size);
    lua_pushlstring(L,v.mv_data,v.mv_size);
    return 2;
}
/* Reseek by key so no native cursor survives a Lua yield or exception. */
#define UP(i) lua_upvalueindex(i)
static int step(lua_State *L) {
    Tx *t=live(L,UP(1));
    MDB_val prefix=arg(L,UP(2)),k=arg(L,UP(4)),v;
    int rev=lua_toboolean(L,UP(3)),first=lua_toboolean(L,UP(5));
    MDB_cursor *c;
    check(L,mdb_cursor_open(t->txn,t->db,&c));
    int rc=mdb_cursor_get(c,&k,&v,k.mv_size ? MDB_SET_RANGE : MDB_FIRST);
    if (rev && rc==MDB_NOTFOUND) rc=mdb_cursor_get(c,&k,&v,MDB_LAST);
    else if (!rc && rev) rc=mdb_cursor_get(c,&k,&v,MDB_PREV);
    else if (!rc && !first) rc=mdb_cursor_get(c,&k,&v,MDB_NEXT);
    mdb_cursor_close(c);
    if (rc==MDB_NOTFOUND) return 0;
    check(L,rc);
    if (k.mv_size<prefix.mv_size || memcmp(k.mv_data,prefix.mv_data,prefix.mv_size)) return 0;
    lua_pushlstring(L,k.mv_data,k.mv_size);
    lua_pushvalue(L,-1); lua_replace(L,UP(4));
    lua_pushboolean(L,0); lua_replace(L,UP(5));
    lua_pushlstring(L,v.mv_data,v.mv_size);
    return 2;
}
static int cursor(lua_State *L) {
    live(L,1); luaL_checkstring(L,2);
    lua_settop(L,3);
    lua_pushvalue(L,2);
    if (lua_toboolean(L,3)) { lua_pushliteral(L,"\xff"); lua_concat(L,2); }
    lua_pushboolean(L,1);
    lua_pushcclosure(L,step,5);
    return 1;
}
static const luaL_Reg env_methods[]={{"capacity",capacity},{"begin",begin},{"close",close_env},{"__gc",close_env},{NULL,NULL}};
static const luaL_Reg tx_methods[]={{"seek",seek_key},{"get",get},{"put",put},{"del",del},{"cursor",cursor},
    {"abort",cancel},{"commit",commit},{"__gc",cancel},{NULL,NULL}};
static void methods(lua_State *L,const char *name,const luaL_Reg *entries) {
    luaL_newmetatable(L,name); luaL_setfuncs(L,entries,0);
    lua_pushvalue(L,-1); lua_setfield(L,-2,"__index"); lua_pop(L,1);
}
int luaopen_lp_lmdb(lua_State *L) {
    methods(L,ENV,env_methods); methods(L,TX,tx_methods);
    lua_newtable(L); lua_pushcfunction(L,open_env); lua_setfield(L,-2,"open");
    return 1;
}
