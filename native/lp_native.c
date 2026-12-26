#include <lua.h>
#include <lauxlib.h>
#include <sqlite3.h>
#include <time.h>
#include <string.h>
#include "tree.h"
#include "compact.inc"
extern unsigned long lp_sql_bytes,lp_sql_syncs;
#define HANDLE "lp.native"
#define DEVICE "lp.partition"
#define KEYREF "lp.key.v1"
void lp_push_key(lua_State *L,const LPKeyRef *ref) {
    LPKeyRef *copy=lua_newuserdatauv(L,sizeof *copy,0);
    *copy=*ref;
    luaL_newmetatable(L,KEYREF);
    lua_pushboolean(L,0); lua_setfield(L,-2,"__metatable");
    lua_setmetatable(L,-2);
}
typedef struct { LPDevice io; int busy; } Partition;
void lp_push_device(lua_State *L,const LPDevice *io) {
    Partition *p=lua_newuserdatauv(L,sizeof *p,0);
    p->io=*io; p->busy=0;
    luaL_newmetatable(L,DEVICE);
    lua_pushboolean(L,0); lua_setfield(L,-2,"__metatable");
    lua_setmetatable(L,-2);
}
typedef struct {
    Tree *tree;
    Partition *partition;
    sqlite3 *sql;
    sqlite3_stmt *stmts[7];
    int active;
    unsigned generation;
} Store;
static Store *handle(lua_State *L) {
    Store *s=luaL_checkudata(L,1,HANDLE);
    luaL_argcheck(L,s->tree||s->sql,1,"closed");
    return s;
}
static int sync_close(lua_State *L) {
    Store *s=handle(L);
    if (!s->tree) return luaL_error(L,"PERSIST.CLOSE_PROVIDER");
    if (s->active) return luaL_error(L,"PERSIST.BUSY");
    int rc=tree_sync_close(&s->tree);
    if (rc<0) return luaL_error(L,"%s",rc==LP_CLOSE_DENIED?"PERSIST.DENIED":
        rc==LP_CLOSE_RECOVERY?"PERSIST.RECOVERY_REQUIRED":"PERSIST.BUSY");
    if (s->partition) s->partition->busy=0;
    memset(s,0,sizeof *s);
    lua_pushboolean(L,rc==0);
    lua_pushinteger(L,rc);
    return 2;
}
static int close_db(lua_State *L) {
    Store *s=luaL_checkudata(L,1,HANDLE);
    if (s->tree) tree_close(s->tree);
    if (s->partition) s->partition->busy=0;
    if (s->sql) {
        for (int i=0;i<7;i++) sqlite3_finalize(s->stmts[i]);
        sqlite3_close(s->sql);
    }
    memset(s,0,sizeof *s);
    return 0;
}
static void exec_sql(lua_State *L,Store *s,const char *cmd) {
    if (sqlite3_exec(s->sql,cmd,NULL,NULL,NULL)!=SQLITE_OK)
        luaL_error(L,"SQL: %s",sqlite3_errmsg(s->sql));
}
/* Aligned sector sizes are exactly representable even with 32-bit Lua
 * integers and IEEE single precision. Never wrap a positive byte count. */
static void push_bytes(lua_State *L,unsigned v) {
#if LUA_MAXINTEGER < UINT32_MAX
    if (v>(unsigned)LUA_MAXINTEGER) { lua_pushnumber(L,(lua_Number)v); return; }
#endif
    lua_pushinteger(L,(lua_Integer)v);
}
static void push_counter(lua_State *L,uint64_t v) {
    if (v>(uint64_t)LUA_MAXINTEGER) lua_pushnumber(L,(lua_Number)v);
    else lua_pushinteger(L,(lua_Integer)v);
}
static int open_db(lua_State *L) {
    Partition *part=luaL_testudata(L,1,DEVICE);
    const char *path=part?NULL:luaL_checkstring(L,1),*mode=luaL_checkstring(L,2);
    if (part && (part->busy || strcmp(mode,"tree"))) return luaL_error(L,"PERSIST.DEVICE_BUSY");
    const LPKeyRef *ref=luaL_testudata(L,4,KEYREF);
    if (lua_isuserdata(L,4) && !ref) return luaL_error(L,"PERSIST.DENIED");
    const char *method=luaL_optstring(L,3,NULL),*key=ref?NULL:luaL_optstring(L,4,NULL);
    luaL_argcheck(L,(!method && !key && !ref) || !strcmp(mode,"tree"),2,"unsupported transform");
    int legacy=lua_toboolean(L,9);
    if (legacy && ((!ref && !key) || lua_toboolean(L,8))) return luaL_error(L,"PERSIST.MIGRATION");
    int wide=!legacy && (key || ref || lua_toboolean(L,8));
    lua_Number cap=luaL_optnumber(L,5,0),threshold=luaL_optnumber(L,6,0);
    lua_Number max=wide?3221225472.0:134217728.0;
    luaL_argcheck(L,cap>=0 && cap<=max && threshold>=0 && threshold<=max &&
        cap==(unsigned)cap && threshold==(unsigned)threshold,5,"PERSIST.SPACE_LIMIT");
    if (wide && (strcmp(mode,"tree") || (!ref && !key))) return luaL_error(L,"PERSIST.KEY_HANDLE");
    int merge=lua_toboolean(L,7);
    Store *s=lua_newuserdatauv(L,sizeof *s,part?1:0);
    memset(s,0,sizeof *s);
    luaL_setmetatable(L,HANDLE);
    if (strcmp(mode,"sqlite")) {
        if (part) {
            lua_pushvalue(L,1);
            lua_setiuservalue(L,-2,1);
        }
        const char *error="PERSIST.TREE_OPEN";
        if (legacy) s->tree=tree_open_legacy(path,part?&part->io:NULL,method,key,ref,&error);
        else if (wide) s->tree=tree_open_large(path,part?&part->io:NULL,0,method,key,ref,&error);
        else s->tree=tree_open_checked(path,!strcmp(mode,"mapped"),method,key,part?&part->io:NULL,ref,&error);
        if (!s->tree) return luaL_error(L,"%s",error);
        tree_merge(s->tree,merge);
        if ((cap || threshold) && tree_limit(s->tree,(unsigned)cap,(unsigned)threshold)) {
            tree_close(s->tree);
            s->tree=NULL;
            return luaL_error(L,"PERSIST.SPACE_LIMIT");
        }
        if (part) { part->busy=1; s->partition=part; }
    } else {
        lp_sql_bytes=lp_sql_syncs=0;
        sqlite3_hard_heap_limit64(256*1024);
        if (sqlite3_open_v2(path,&s->sql,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,
            "phone-prototype")!=SQLITE_OK) return luaL_error(L,"PERSIST.SQLITE_OPEN");
        exec_sql(L,s,"PRAGMA page_size=4096; PRAGMA journal_mode=DELETE;"
            "PRAGMA synchronous=FULL; PRAGMA cache_size=-64;"
            "CREATE TABLE IF NOT EXISTS kv(k BLOB PRIMARY KEY,v BLOB NOT NULL) WITHOUT ROWID;");
        static const char *const sql[]={
            "SELECT k,v FROM kv WHERE k=?",
            "SELECT k,v FROM kv WHERE k>=? ORDER BY k LIMIT 1",
            "SELECT k,v FROM kv WHERE k>? ORDER BY k LIMIT 1",
            "SELECT k,v FROM kv WHERE k<=? ORDER BY k DESC LIMIT 1",
            "SELECT k,v FROM kv WHERE k<? ORDER BY k DESC LIMIT 1",
            "INSERT INTO kv VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v",
            "DELETE FROM kv WHERE k=?"};
        for (int i=0;i<7;i++)
            if (sqlite3_prepare_v2(s->sql,sql[i],-1,&s->stmts[i],NULL)!=SQLITE_OK)
                return luaL_error(L,"PERSIST.SQLITE_PREPARE");
    }
    return 1;
}
static int last_cause(lua_State *L) {
    Store *s=handle(L);
    lua_pushstring(L,tree_cause(s->tree,NULL));
    return 1;
}
static int authorize(lua_State *L) {
    Store *s=handle(L);
    if (!s->tree || !tree_authorized(s->tree)) return luaL_error(L,"PERSIST.DENIED");
    return 0;
}
static int begin(lua_State *L) {
    Store *s=handle(L);
    if (s->active) return luaL_error(L,"PERSIST.BUSY");
    int w=lua_toboolean(L,2);
    if (s->sql) exec_sql(L,s,w?"BEGIN IMMEDIATE":"BEGIN");
    else if (tree_begin(s->tree)) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.REOPEN"));
    s->active=w?2:1;
    s->generation++;
    return 0;
}
static int finish(lua_State *L) {
    Store *s=handle(L);
    int commit=lua_toboolean(L,2);
    if (!s->active) return 0;
    if (s->sql) {
        if (!sqlite3_get_autocommit(s->sql)) exec_sql(L,s,commit?"COMMIT":"ROLLBACK");
    } else if (commit) {
        int rc=tree_commit(s->tree);
        if (rc) return luaL_error(L,"%s",rc==-2?"PERSIST.OUTCOME_UNKNOWN":tree_cause(s->tree,"PERSIST.COMMIT"));
    } else tree_abort(s->tree);
    s->active=0;
    return 0;
}
static void read_key(lua_State *L,Item *r) {
    size_t n;
    const char *k=luaL_checklstring(L,2,&n);
    if (n>sizeof r->key) luaL_error(L,"PERSIST.KEY_LIMIT");
    r->n=(int)n;
    memcpy(r->key,k,n);
}
static int operate(Store *s,int i,Item *r) {
    sqlite3_stmt *q=s->stmts[i];
    int rc=sqlite3_bind_blob(q,1,r->key,r->n,SQLITE_STATIC);
    if (rc==SQLITE_OK && i==5) rc=sqlite3_bind_blob(q,2,r->value,r->m,SQLITE_STATIC);
    if (rc==SQLITE_OK) rc=sqlite3_step(q);
    if (rc==SQLITE_ROW) {
        r->n=sqlite3_column_bytes(q,0);
        r->m=sqlite3_column_bytes(q,1);
        if ((size_t)r->n>sizeof r->key || (size_t)r->m>sizeof r->value) rc=SQLITE_TOOBIG;
        else {
            if (r->n) memcpy(r->key,sqlite3_column_blob(q,0),r->n);
            if (r->m) memcpy(r->value,sqlite3_column_blob(q,1),r->m);
        }
    }
    sqlite3_reset(q);
    sqlite3_clear_bindings(q);
    return rc==SQLITE_ROW?1:rc==SQLITE_DONE?0:-1;
}
/* Called only after the compact encoder has validated every field. The
 * existing transaction owns both writes, including recovery on failure. */
static int store_compact(lua_State *L,const unsigned char *raw,size_t n) {
    Store *s=luaL_checkudata(L,2,HANDLE);
    if(s->active!=2 || !s->tree) return luaL_error(L,"PERSIST.READ_ONLY");
    Item r;
    size_t len;
    const char *k=luaL_checklstring(L,3,&len);
    if(len!=8 || k[0]!='r' || k[3]!='i' || n>sizeof r.value)
        return luaL_error(L,"PERSIST.FORMAT");
    int indexed=!lua_isnil(L,4);
    uint32_t number=0;
    const char *tag=NULL;
    if(indexed){
        tag=luaL_checklstring(L,4,&len);
        if(len!=1) return luaL_error(L,"PERSIST.INDEX");
        number=(uint32_t)integer32(L,5)^0x80000000u;
    }
    memcpy(r.key,k,8);r.n=8;memcpy(r.value,raw,n);r.m=(int)n;
    if(tree_change(s->tree,&r,0)) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
    if(indexed){
        r.key[0]='x';r.key[3]=(unsigned char)*tag;r.key[4]='i';
        store_be(r.key+5,number,4);
        memcpy(r.key+9,k+3,5);r.n=14;
        memcpy(r.value,k+3,5);r.m=5;
        if(tree_change(s->tree,&r,0)) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
    }
    return 0;
}
static int put(lua_State *L) {
    Store *s=handle(L);
    if (s->active!=2) return luaL_error(L,"PERSIST.READ_ONLY");
    Item r;
    read_key(L,&r);
    int del=lua_isnil(L,3);
    if (!del) {
        size_t n;
        const char *v=luaL_checklstring(L,3,&n);
        if (n>sizeof r.value) return luaL_error(L,"PERSIST.VALUE_LIMIT");
        memcpy(r.value,v,n); r.m=(int)n;
    }
    if (s->sql?operate(s,del?6:5,&r):tree_change(s->tree,&r,del))
        return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
    return 0;
}
static int seek(lua_State *L) {
    Store *s=handle(L);
    if (!s->active) return luaL_error(L,"PERSIST.EXPIRED");
    Item r;
    read_key(L,&r);
    int dir=luaL_checkinteger(L,3),strict=lua_toboolean(L,4);
    int rc=s->sql?operate(s,dir?(dir>0?1:3)+strict:0,&r):tree_find(s->tree,&r,dir,strict);
    if (rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
    if (!rc) return 0;
    if(!dir && lua_toboolean(L,5)){
        lua_pushlstring(L,(char *)r.value,r.m);
        return 1;
    }
    lua_pushlstring(L,(char *)r.key,r.n);
    lua_pushlstring(L,(char *)r.value,r.m);
    return 2;
}
/* Batch exact reads in one binding call. The caller owns the transaction. */
static int many(lua_State *L) {
    Store *s=handle(L);
    if(s->active!=1 || !s->tree) return luaL_error(L,"PERSIST.READ_ONLY");
    luaL_checktype(L,2,LUA_TTABLE);
    size_t n=lua_rawlen(L,2);
    luaL_argcheck(L,n<=256,2,"batch");
    lua_createtable(L,(int)n,0);
    int out=lua_gettop(L);
    for(size_t i=1;i<=n;i++){
        Item r;
        lua_rawgeti(L,2,(lua_Integer)i);
        luaL_checktype(L,-1,LUA_TSTRING);
        size_t len;
        const char *key=luaL_checklstring(L,-1,&len);
        luaL_argcheck(L,len<=sizeof r.key,2,"key");
        memcpy(r.key,key,len);r.n=(int)len;
        int rc=tree_find(s->tree,&r,0,0);
        if(rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
        if(rc){lua_pushlstring(L,(char *)r.value,r.m);lua_rawseti(L,out,(lua_Integer)i);}
        lua_pop(L,1);
    }
    return 1;
}
typedef struct {TreeCursor cursor;unsigned generation;int reverse,done;} Scan;
static int next_item(lua_State *L) {
    Store *s=luaL_checkudata(L,lua_upvalueindex(1),HANDLE);
    Scan *scan=lua_touserdata(L,lua_upvalueindex(2));
    if(s->active!=1 || s->generation!=scan->generation || !s->tree)
        return luaL_error(L,"PERSIST.EXPIRED");
    if(scan->done) return 0;
    Item r;
    size_t len;
    const char *prefix=lua_tolstring(L,lua_upvalueindex(3),&len);
    if(!scan->cursor.page[0]){
        memcpy(r.key,prefix,len);
        r.n=(int)len;
        if(scan->reverse){
            while(r.n && r.key[r.n-1]==255) r.n--;
            if(r.n) r.key[r.n-1]++;
            else { memset(r.key,255,sizeof r.key);r.n=sizeof r.key; }
        }
    }
    int rc=tree_next(s->tree,&scan->cursor,&r,scan->reverse);
    if(rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
    if(!rc || (size_t)r.n<len || memcmp(r.key,prefix,len)){scan->done=1;return 0;}
    lua_pushlstring(L,(const char *)r.key,r.n);
    lua_pushlstring(L,(const char *)r.value,r.m);
    return 2;
}
static int cursor(lua_State *L){
    Store *s=handle(L);
    if(!s->tree || s->active!=1) return luaL_error(L,"PERSIST.EXPIRED");
    size_t n;
    luaL_checklstring(L,2,&n);
    if(n>256) return luaL_error(L,"PERSIST.KEY_LIMIT");
    lua_pushvalue(L,1);
    Scan *scan=lua_newuserdatauv(L,sizeof *scan,0);
    memset(scan,0,sizeof *scan);
    scan->generation=s->generation;
    scan->reverse=lua_toboolean(L,3);
    lua_pushvalue(L,2);
    lua_pushcclosure(L,next_item,3);
    return 1;
}
#include "window.inc"
static int compact_step(lua_State *L) {
    Store *s=handle(L);
    lua_Integer budget=luaL_optinteger(L,2,4);
    if (budget<1 || budget>32) return luaL_error(L,"PERSIST.COMPACT_BUDGET");
    if (!s->tree || s->active) return luaL_error(L,"PERSIST.BUSY");
    s->generation++;
    int rc=tree_compact(s->tree,(unsigned)budget);
    if (rc<0) return luaL_error(L,"%s",rc==-2?"PERSIST.OUTCOME_UNKNOWN":tree_cause(s->tree,"PERSIST.COMPACT"));
    lua_pushboolean(L,rc==0);
    return 1;
}
static int limits(lua_State *L) {
    Store *s=handle(L);
    if (!s->tree) return luaL_error(L,"PERSIST.PLAN");
    TreeLimits m=tree_limits(s->tree);
    lua_createtable(L,0,8);
#define LIMIT(k) push_bytes(L,m.k); lua_setfield(L,-2,#k)
    LIMIT(keyBytes); LIMIT(valueBytes); LIMIT(dirtyPages); LIMIT(unitBytes);
    LIMIT(volumeBytes); LIMIT(limitBytes);
#undef LIMIT
    lua_pushboolean(L,m.largeVolume); lua_setfield(L,-2,"largeVolume");
    lua_pushboolean(L,m.framed); lua_setfield(L,-2,"framed");
    lua_pushboolean(L,m.fixedMedia); lua_setfield(L,-2,"fixedMedia");
    return 1;
}
static int space(lua_State *L) {
    Store *s=handle(L);
    Space m;
    if (!s->tree || s->active || tree_space(s->tree,&m)) return luaL_error(L,"PERSIST.SPACE");
    lua_newtable(L);
#define FIELD(k) push_bytes(L,m.k); lua_setfield(L,-2,#k)
    lua_pushboolean(L,m.fixedMedia); lua_setfield(L,-2,"fixedMedia");
    FIELD(metadataBytes); FIELD(fileBytes); FIELD(limitBytes); FIELD(liveBytes); FIELD(previousBytes);
    FIELD(reusableBytes); FIELD(tailBytes); FIELD(merges); FIELD(trims); FIELD(trimErrors); FIELD(unitBytes);
#undef FIELD
    return 1;
}
static int cache_limit(lua_State *L) {
    Store *s=handle(L);
    if (!s->tree || s->active) return luaL_error(L,"PERSIST.BUSY");
    lua_Integer pages=luaL_checkinteger(L,2);
    if (pages<16 || pages>2048 || tree_cache_limit(s->tree,(unsigned)pages))
        return luaL_error(L,"PERSIST.CACHE_LIMIT");
    if (lua_toboolean(L,3)) tree_cache_purge(s->tree);
    return 0;
}
static int metrics(lua_State *L) {
    Store *s=handle(L);
    lua_newtable(L);
    if (s->tree) {
        Metrics m=tree_metrics(s->tree);
        push_counter(L,m.reads); lua_setfield(L,-2,"reads");
        lua_pushinteger(L,m.cachePages); lua_setfield(L,-2,"cachePages");
        lua_pushinteger(L,m.cacheBytes); lua_setfield(L,-2,"cacheBytes");
        lua_pushinteger(L,m.cacheLimit); lua_setfield(L,-2,"cacheLimit");
        lua_pushinteger(L,m.hits); lua_setfield(L,-2,"hits");
        lua_pushinteger(L,m.evictions); lua_setfield(L,-2,"evictions");
        lua_pushinteger(L,m.growthFailures); lua_setfield(L,-2,"growthFailures");
        lua_pushinteger(L,m.nativeBytes); lua_setfield(L,-2,"nativeBytes");
        lua_pushinteger(L,m.nativePeak); lua_setfield(L,-2,"nativePeak");
        lua_pushinteger(L,m.workspace); lua_setfield(L,-2,"workspace");
        lua_pushinteger(L,m.peak); lua_setfield(L,-2,"peakPages");
        push_counter(L,m.written); lua_setfield(L,-2,"bytes");
        push_counter(L,m.syncs); lua_setfield(L,-2,"syncs");
    } else {
        lua_pushinteger(L,lp_sql_bytes); lua_setfield(L,-2,"bytes");
        lua_pushinteger(L,lp_sql_syncs); lua_setfield(L,-2,"syncs");
        lua_pushinteger(L,sqlite3_memory_highwater(0)); lua_setfield(L,-2,"sqliteHeap");
    }
    return 1;
}
static int now(lua_State *L) {
#ifdef CONFIG_ARCH_SIM
    extern uint64_t host_gettime(_Bool);
    lua_pushinteger(L,(host_gettime(0)/1000)%2000000000u);
#else
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC,&t);
    lua_pushinteger(L,(t.tv_sec%2000)*1000000+t.tv_nsec/1000);
#endif
    return 1;
}
int luaopen_lp_native(lua_State *L) {
    static const luaL_Reg methods[]={{"cause",last_cause},{"authorize",authorize},{"begin",begin},{"finish",finish},{"put",put},
        {"window",window},{"cursor",cursor},{"seek",seek},{"many",many},{"compactStep",compact_step},{"limits",limits},{"space",space},{"cacheLimit",cache_limit},{"metrics",metrics},{"syncAndClose",sync_close},{"close",close_db},{"__gc",close_db},{NULL,NULL}};
    luaL_newmetatable(L,HANDLE);
    luaL_setfuncs(L,methods,0);
    lua_pushvalue(L,-1); lua_setfield(L,-2,"__index"); lua_pop(L,1);
    lua_newtable(L);
#ifdef LP_FRAMES
    lua_pushinteger(L,1); lua_setfield(L,-2,"frames");
#ifdef LP_INTERNAL_RAM32
    lua_pushinteger(L,32); lua_setfield(L,-2,"internalCacheLimit");
#endif
    lua_pushboolean(L,1); lua_setfield(L,-2,"largeVolume");
#endif
    lua_pushboolean(L,1); lua_setfield(L,-2,"staging");
    lua_pushboolean(L,1); lua_setfield(L,-2,"largeWindows");
    lua_pushboolean(L,1); lua_setfield(L,-2,"lookup");
    lua_pushboolean(L,1); lua_setfield(L,-2,"many");
    lua_pushcfunction(L,compact_factory); lua_setfield(L,-2,"compact");
    lua_pushcfunction(L,open_db); lua_setfield(L,-2,"open");
    lua_pushcfunction(L,now); lua_setfield(L,-2,"clock");
    return 1;
}
