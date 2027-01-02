#include <lua.h>
#include <lauxlib.h>
#ifndef LP_NO_SQLITE
#include <sqlite3.h>
#endif
#include <time.h>
#include <string.h>
#include "tree.h"
#ifdef LP_SENSITIVE
#include "sensitive.h"
#endif
#include "compact.inc"
#ifndef LP_NO_SQLITE
extern unsigned long lp_sql_bytes,lp_sql_syncs;
#endif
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
#ifndef LP_NO_SQLITE
    sqlite3 *sql;
    sqlite3_stmt *stmts[7];
#endif
    int active;
    unsigned generation;
} Store;
static Store *handle(lua_State *L) {
    Store *s=luaL_checkudata(L,1,HANDLE);
#ifndef LP_NO_SQLITE
    luaL_argcheck(L,s->tree||s->sql,1,"closed");
#else
    luaL_argcheck(L,s->tree,1,"closed");
#endif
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
#ifndef LP_NO_SQLITE
    if (s->sql) {
        for (int i=0;i<7;i++) sqlite3_finalize(s->stmts[i]);
        sqlite3_close(s->sql);
    }
#endif
    memset(s,0,sizeof *s);
    return 0;
}
#ifndef LP_NO_SQLITE
static void exec_sql(lua_State *L,Store *s,const char *cmd) {
    if (sqlite3_exec(s->sql,cmd,NULL,NULL,NULL)!=SQLITE_OK)
        luaL_error(L,"SQL: %s",sqlite3_errmsg(s->sql));
}
#endif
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
#ifndef LP_NO_SQLITE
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
#else
        return luaL_error(L,"PERSIST.SQLITE_UNAVAILABLE");
#endif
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
#ifndef LP_NO_SQLITE
    if (s->sql) exec_sql(L,s,w?"BEGIN IMMEDIATE":"BEGIN");
    else
#endif
    if (tree_begin(s->tree)) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.REOPEN"));
    s->active=w?2:1;
    s->generation++;
    return 0;
}
static int finish(lua_State *L) {
    Store *s=handle(L);
    int commit=lua_toboolean(L,2);
    if (!s->active) return 0;
#ifndef LP_NO_SQLITE
    if (s->sql) {
        if (!sqlite3_get_autocommit(s->sql)) exec_sql(L,s,commit?"COMMIT":"ROLLBACK");
    } else
#endif
    if (commit) {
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
#ifndef LP_NO_SQLITE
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
#endif
static int edit_component(unsigned char *,uint32_t);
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
    uint32_t number=0,second=0;
    const char *tag=NULL;
    char space='x';
    if(indexed){
        tag=luaL_checklstring(L,4,&len);
        if(len==4 && (*tag=='z' || *tag=='Z') && !memcmp(tag+1,k+1,2)) {
            space=*tag;
            second=(uint32_t)integer32(L,6);
        } else if(len==2 && *tag=='X') space=*tag++;
        else if(len!=1) return luaL_error(L,"PERSIST.INDEX");
        number=(uint32_t)integer32(L,5);
    }
    memcpy(r.key,k,8);r.n=8;memcpy(r.value,raw,n);r.m=(int)n;
    if(tree_change(s->tree,&r,0)) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
    if(indexed){
        if(space=='z' || space=='Z') {
            memcpy(r.key,tag,4);
            r.n=4+edit_component(r.key+4,number);
            r.n+=edit_component(r.key+r.n,second);
            r.m=0;
        } else {
            r.key[0]=space;r.key[3]=(unsigned char)*tag;r.key[4]='i';
            store_be(r.key+5,number^0x80000000u,4);
            r.n=9;
            memcpy(r.value,k+3,5);r.m=5;
        }
        memcpy(r.key+r.n,k+3,5);r.n+=5;
        int rc=(space=='z' || space=='Z')?tree_pair_change(s->tree,&r,0):tree_change(s->tree,&r,0);
        if(rc) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
    }
    return 0;
}
/* Each scan owns one copy of the current encoded row. No cache pointer
 * survives a Lua callback. A writer generation fences escaped closures. */
typedef struct {
    Item row;
    unsigned generation, revision;
    uint16_t offset[16];
    unsigned char last[8], route[4], slots[2];
    int ready;
} EditScan;
#define EDIT_SCAN "lp.edit.scan"
static int edit_close(lua_State *L) {
    EditScan *scan=luaL_checkudata(L,1,EDIT_SCAN);
    volatile unsigned char *p=(volatile unsigned char *)scan;
    for(size_t i=0;i<sizeof *scan;i++) p[i]=0;
    scan->ready=-1;
    return 0;
}
static Store *edit_owner(lua_State *L,EditScan *scan) {
    Store *s=lua_touserdata(L,lua_upvalueindex(4));
    if (scan->ready<0 || s->active!=2 || !s->tree || s->generation!=scan->generation)
        luaL_error(L,"PERSIST.EXPIRED");
    return s;
}
static int edit_next(lua_State *L) {
    EditScan *scan=lua_touserdata(L,lua_upvalueindex(5));
    Store *s=edit_owner(L,scan);
    Item *r=&scan->row;
    if (lua_toboolean(L,1)) {
        if (tree_flush_keys(s->tree)) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
        lua_pushlstring(L,(const char *)scan->last,8);
        return 1;
    }
    scan->ready=0;
    int rc=tree_primary_next(s->tree,r,r->n!=3);
    if(rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
    if(!rc || r->n<3 || memcmp(r->key,lua_tostring(L,lua_upvalueindex(6)),3)) return 0;
    /* Text keys follow integers. Let the ordinary scanner handle the tail. */
    if(r->n!=8 || r->key[3]!='i') {
        lua_pushboolean(L,0);
        return 1;
    }
    memcpy(scan->last,r->key,8);
    lua_settop(L,1);
    lua_pushinteger(L,(int32_t)(load_be(r->key+4,4)^0x80000000u));
    decode_fields(L,r->value,r->m,scan->offset);
    lua_pop(L,1); /* revision */
    scan->ready=1;
    return 1;
}
/* The ordinary slot map deliberately excludes all index dependencies.
 * Opt in only for a single routed scalar or compact pair of required ints.
 * Keep one-based slot numbers so zero always means general staging. */
static void edit_index(lua_State *L,EditScan *scan,const char *prefix) {
    scan->slots[0]=scan->slots[1]=0;
    if(lua_type(L,6)!=LUA_TSTRING || lua_rawlen(L,6)!=4) return;
    const char *route=lua_tostring(L,6);
    int pair=route[0]=='z' || route[0]=='Z';
    if((!pair && route[0]!='x' && route[0]!='X') || memcmp(prefix+1,route+1,2)) return;
    if(!lua_getupvalue(L,2,1) || !lua_getupvalue(L,2,2)) luaL_error(L,"PERSIST.FIELDS");
    size_t n;
    const char *types=lua_tolstring(L,-2,&n);
    unsigned char slots[2]={0,0};
    for(size_t i=0;i<n;i++) {
        if(types[i]!='i') continue;
        lua_rawgeti(L,-1,i+1);
        if(lua_rawequal(L,-1,7)) slots[0]=(unsigned char)(i+1);
        if(pair && lua_rawequal(L,-1,8)) slots[1]=(unsigned char)(i+1);
        lua_pop(L,1);
    }
    lua_pop(L,2);
    if(!slots[0] || (pair && (!slots[1] || slots[0]==slots[1]))) return;
    memcpy(scan->route,route,4);
    memcpy(scan->slots,slots,2);
}
/* Byte-for-byte equivalent of ranges.squeeze(packed.key(integer)). */
static int edit_component(unsigned char *p,uint32_t x) {
    if(x<64) { p[0]=(unsigned char)(17+x); return 1; }
    if(x<4096) { p[0]=(unsigned char)(81+(x>>8)); p[1]=(unsigned char)x; return 2; }
    p[0]=(x>>31)?16:97;
    store_be(p+1,x^0x80000000u,4);
    return 5;
}
static void edit_rekey(lua_State *L,Store *s,EditScan *scan,uint32_t keys[2][2]) {
    /* The primary write consumed its payload. Reuse its Item to avoid
     * another 2 KiB stack frame, then restore the primary scan position. */
    Item *r=&scan->row;
    memcpy(r->key,scan->route,4);
    for(int j=0;j<2;j++) {
        int n=4;
        if(scan->slots[1]) {
            n+=edit_component(r->key+n,keys[j][0]);
            n+=edit_component(r->key+n,keys[j][1]);
            r->m=0;
        } else {
            r->key[n++]='i';
            store_be(r->key+n,keys[j][0]^0x80000000u,4);
            n+=4;
            memcpy(r->value,scan->last+3,5);
            r->m=5;
        }
        memcpy(r->key+n,scan->last+3,5);
        r->n=n+5;
        int rc=scan->slots[1]?tree_pair_change(s->tree,r,j==0):tree_change(s->tree,r,j==0);
        if(rc) luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
    }
    memcpy(r->key,scan->last,8);
    r->n=8;
}
/* Changes stay private until every field has passed validation. Defer
 * one resizing byte string until the end so other offsets remain valid.
 * If a patch needs general staging, discard the scratch edits. */
static int edit_patch(lua_State *L) {
    EditScan *scan=lua_touserdata(L,lua_upvalueindex(5));
    Store *s=edit_owner(L,scan);
    Item *r=&scan->row;
    if (!scan->ready) return luaL_error(L,"PERSIST.EXPIRED");
    scan->ready=0;
    lua_settop(L,3);
    if (!lua_istable(L,1)) return luaL_error(L,"PERSIST.PATCH");
    int dirty=0,rekey=0;
    uint32_t keys[2][2];
    if(lua_getmetatable(L,1)) goto fallback;
    size_t count, length=0;
    const unsigned char *types=(const unsigned char *)lua_tolstring(L,lua_upvalueindex(1),&count);
    const char *replacement=NULL;
    unsigned char *resize=NULL;
    lua_pushnil(L);
    while(lua_next(L,1)) {
        /* Unnumbered fields must match an eligible key component. */
        lua_pushvalue(L,-2);
        lua_rawget(L,lua_upvalueindex(6));
        lua_Integer slot=lua_tointeger(L,-1);
        lua_pop(L,1);
        int component=-1;
        if(!slot && scan->slots[0]) {
            for(int j=0;j<2 && scan->slots[j];j++) {
                lua_rawgeti(L,lua_upvalueindex(2),scan->slots[j]);
                int match=lua_rawequal(L,-1,-3);
                lua_pop(L,1);
                if(match) { component=j; slot=scan->slots[j]; break; }
            }
        }
        if (slot<1 || (size_t)slot>count) goto fallback;
        size_t i=(size_t)slot-1;
        if(!scan->offset[i]) goto fallback;
        unsigned char *p=r->value+scan->offset[i];
        int kind=types[i]&127;
        if (kind=='i' && lua_isinteger(L,-1)) {
            lua_Integer x=lua_tointeger(L,-1);
            if (x<INT32_MIN || x>INT32_MAX) goto fallback;
            if (load_be(p,4)!=(uint32_t)x) {
                if(component>=0) {
                    if(!rekey) {
                        for(int j=0;j<2 && scan->slots[j];j++) {
                            unsigned pos=scan->offset[scan->slots[j]-1];
                            keys[0][j]=keys[1][j]=load_be(r->value+pos,4);
                        }
                        rekey=1;
                    }
                    keys[1][component]=(uint32_t)x;
                }
                store_be(p,(uint32_t)x,4);
                dirty=1;
            }
        } else if(kind=='b' && lua_isboolean(L,-1)) {
            unsigned bits=load_be(r->value+7,2);
            if (((bits>>i)&1)!=(unsigned)lua_toboolean(L,-1)) {
                store_be(r->value+7,bits^(1u<<i),2);
                dirty=1;
            }
        } else if(kind=='s' && lua_type(L,-1)==LUA_TSTRING) {
            size_t n;
            const char *v=lua_tolstring(L,-1,&n);
            if(n!=load_be(p,2)) {
                if(resize || n>sizeof r->value-(r->m-load_be(p,2))) goto fallback;
                resize=p;
                replacement=v;
                length=n;
            } else if(memcmp(p+2,v,n)) {
                memcpy(p+2,v,n);
                dirty=1;
            }
        } else goto fallback;
        lua_pop(L,1);
    }
    if(!dirty && !resize) {
        lua_pushboolean(L,0);
        return 1;
    }
    if(!lua_toboolean(L,2)) return luaL_error(L,"PERSIST.CHANGE_LIMIT");
    if(resize) {
        int old=(int)load_be(resize,2);
        unsigned char *tail=resize+2+old;
        memmove(resize+2+length,tail,(size_t)(r->value+r->m-tail));
        store_be(resize,(uint32_t)length,2);
        memcpy(resize+2,replacement,length);
        r->m+=(int)length-old;
    }
    store_be(r->value+1,scan->revision,4);
    if(lua_istable(L,3)) {
        lua_pushliteral(L,"index");
        lua_setfield(L,3,"phase");
    }
    if(tree_change(s->tree,r,0)) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
    if(rekey) edit_rekey(L,s,scan,keys);
    lua_pushboolean(L,1);
    return 1;
fallback:
    lua_pushnil(L);
    lua_pushlstring(L,(const char *)r->key,r->n);
    if (dirty) return 2; /* the caller must read the original again */
    lua_pushlstring(L,(const char *)r->value,r->m);
    return 3;
}
static int edit_scan(lua_State *L) {
    Store *s=handle(L);
    if (s->active!=2 || !s->tree) return luaL_error(L,"PERSIST.READ_ONLY");
    if(lua_tocfunction(L,2)!=compact_decode) return 0;
    size_t n;
    const char *prefix=luaL_checklstring(L,3,&n);
    luaL_argcheck(L,n==3 && prefix[0]=='r',3,"PERSIST.KEY");
    const char *key=lua_isnil(L,4)?prefix:luaL_checklstring(L,4,&n);
    if(n!=3 && (n!=8 || key[3]!='i')) return 0;
    luaL_argcheck(L,!memcmp(prefix,key,3),4,"PERSIST.KEY");
    int rev=integer32(L,5);
    luaL_argcheck(L,rev>0,5,"PERSIST.INTEGER");
    lua_settop(L,8);
    EditScan *scan=lua_newuserdatauv(L,sizeof *scan,0);
    if(luaL_newmetatable(L,EDIT_SCAN)) {
        lua_pushcfunction(L,edit_close);
        lua_setfield(L,-2,"__close");
    }
    lua_setmetatable(L,-2);
    edit_index(L,scan,prefix);
    memset(scan->last,0,sizeof scan->last);
    scan->generation=s->generation;
    scan->revision=rev;
    scan->ready=0;
    scan->row.n=(int)n;
    memcpy(scan->row.key,key,n);
    /* Both closures share the validated compact schema and this writer.
     * The last upvalue is the prefix for reads or the slot map for edits. */
    for(int f=0;f<2;f++) {
        for(int i=1;i<=3;i++)
            if(!lua_getupvalue(L,2,i)) return luaL_error(L,"PERSIST.FIELDS");
        lua_pushvalue(L,1);
        lua_pushvalue(L,9);
        if(!f) lua_pushvalue(L,3);
        else if(!lua_getupvalue(L,2,4)) return luaL_error(L,"PERSIST.FIELDS");
        lua_pushcclosure(L,f?edit_patch:edit_next,6);
    }
    lua_pushvalue(L,9);
    return 3;
}
static int flush_keys(lua_State *L) {
    Store *s=handle(L);
    if (s->active!=2 || !s->tree) return luaL_error(L,"PERSIST.READ_ONLY");
    if (tree_flush_keys(s->tree)) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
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
#ifndef LP_NO_SQLITE
    if (s->sql?operate(s,del?6:5,&r):tree_change(s->tree,&r,del))
#else
    if (tree_change(s->tree,&r,del))
#endif
        return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.WRITE"));
    return 0;
}
static int seek(lua_State *L) {
    Store *s=handle(L);
    if (!s->active) return luaL_error(L,"PERSIST.EXPIRED");
    Item r;
    read_key(L,&r);
    int dir=luaL_checkinteger(L,3),strict=lua_toboolean(L,4);
#ifndef LP_NO_SQLITE
    int rc=s->sql?operate(s,dir?(dir>0?1:3)+strict:0,&r):tree_find(s->tree,&r,dir,strict);
#else
    int rc=tree_find(s->tree,&r,dir,strict);
#endif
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
    lua_createtable(L,0,11);
#define LIMIT(k) push_bytes(L,m.k); lua_setfield(L,-2,#k)
    LIMIT(keyBytes); LIMIT(valueBytes); LIMIT(dirtyPages); LIMIT(unitBytes);
    LIMIT(volumeBytes); LIMIT(limitBytes);
#undef LIMIT
    lua_pushboolean(L,m.largeVolume); lua_setfield(L,-2,"largeVolume");
    lua_pushboolean(L,m.framed); lua_setfield(L,-2,"framed");
    lua_pushboolean(L,m.fixedMedia); lua_setfield(L,-2,"fixedMedia");
    lua_pushboolean(L,m.spillSupported); lua_setfield(L,-2,"spillSupported");
    lua_pushboolean(L,m.spillEnabled); lua_setfield(L,-2,"spillEnabled");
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
static int index_free(lua_State *L) {
    Store *s=handle(L);
    unsigned bytes;
    if (s->active || tree_filesystem_free(s->tree,&bytes)) return 0;
    push_bytes(L,bytes);
    return 1;
}
static int index_limit(lua_State *L) {
    Store *s=handle(L);
    double bytes=luaL_checknumber(L,2), trim=luaL_checknumber(L,3);
    if (!s->tree || s->active || !(bytes>=0 && bytes<=UINT32_MAX) ||
        !(trim>=0 && trim<=UINT32_MAX) || bytes!=(unsigned)bytes || trim!=(unsigned)trim ||
        tree_limit(s->tree,(unsigned)bytes,(unsigned)trim))
        return luaL_error(L,"PERSIST.SPACE_LIMIT");
    return 0;
}
static int pressure(lua_State *L) {
    Store *s=handle(L);
    if (!s->tree || s->active!=2) return luaL_error(L,"PERSIST.EXPIRED");
    unsigned dirty;
    int spilled;
    unsigned limit=tree_pressure(s->tree,&dirty,&spilled);
    if (!limit) return 0;
    lua_pushinteger(L,dirty);
    lua_pushinteger(L,limit);
    lua_pushboolean(L,spilled);
    return 3;
}
static int dirty_limit(lua_State *L) {
    Store *s=handle(L);
    lua_Integer pages=luaL_checkinteger(L,2);
    lua_Integer base=luaL_optinteger(L,3,0);
    if (!s->tree || pages<0 || pages>128 || base<0 || base>128 ||
        tree_dirty_limit(s->tree,(unsigned)pages))
        return luaL_error(L,"PERSIST.DIRTY_LIMIT");
    if (base && tree_dirty_base(s->tree,(unsigned)base)) return luaL_error(L,"PERSIST.ALLOCATION");
    return 0;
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
        push_counter(L,m.frameWrites); lua_setfield(L,-2,"frameWrites");
        push_counter(L,m.frameBytes); lua_setfield(L,-2,"frameBytes");
        push_counter(L,m.metadataReads); lua_setfield(L,-2,"metadataReads");
        push_counter(L,m.metadataWrites); lua_setfield(L,-2,"metadataWrites");
        push_counter(L,m.metadataBytes); lua_setfield(L,-2,"metadataBytes");
        push_counter(L,m.dirtySpills); lua_setfield(L,-2,"dirtySpills");
        push_counter(L,m.spillBytes); lua_setfield(L,-2,"spillBytes");
        push_counter(L,m.spillRewrites); lua_setfield(L,-2,"spillRewrites");
        push_counter(L,m.bufferedSpills); lua_setfield(L,-2,"bufferedSpills");
        push_counter(L,m.bufferedReads); lua_setfield(L,-2,"bufferedReads");
        push_counter(L,m.elidedSpills); lua_setfield(L,-2,"elidedSpills");
#ifndef LP_NO_SQLITE
    } else {
        lua_pushinteger(L,lp_sql_bytes); lua_setfield(L,-2,"bytes");
        lua_pushinteger(L,lp_sql_syncs); lua_setfield(L,-2,"syncs");
        lua_pushinteger(L,sqlite3_memory_highwater(0)); lua_setfield(L,-2,"sqliteHeap");
#endif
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
#ifdef LP_SENSITIVE
static int sensitive_gc(lua_State *L) {
    lua_pushstring(L,lp_sensitive_gc_mode(L));
    return 1;
}
#endif
int luaopen_lp_native(lua_State *L) {
    static const luaL_Reg methods[]={{"cause",last_cause},{"authorize",authorize},{"begin",begin},{"finish",finish},{"put",put},
        {"nextFlag",next_flag},{"window",window},{"compoundWindow",compound_window},{"getMany",get_many},{"cursor",cursor},{"seek",seek},{"updates",edit_scan},{"flushKeys",flush_keys},{"compactStep",compact_step},{"limits",limits},{"space",space},{"indexLimit",index_limit},{"indexFree",index_free},{"pressure",pressure},{"dirtyLimit",dirty_limit},{"cacheLimit",cache_limit},{"metrics",metrics},{"syncAndClose",sync_close},{"close",close_db},{"__gc",close_db},{NULL,NULL}};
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
    lua_pushboolean(L,1); lua_setfield(L,-2,"indexRoutes");
    lua_pushboolean(L,1); lua_setfield(L,-2,"compoundStage");
    lua_pushboolean(L,1); lua_setfield(L,-2,"indexOnlyWindow");
    lua_pushcfunction(L,compact_factory); lua_setfield(L,-2,"compact");
    lua_pushboolean(L,1); lua_setfield(L,-2,"compactFloat");
#ifdef LP_HOST_MBED
    lua_pushliteral(L,"mbedtls"); lua_setfield(L,-2,"hostKeyFileCrypto");
#elif defined(LP_HOST_TRANSFORMS)
    lua_pushliteral(L,"openssl"); lua_setfield(L,-2,"hostKeyFileCrypto");
#endif
    lua_pushcfunction(L,open_db); lua_setfield(L,-2,"open");
    lua_pushcfunction(L,now); lua_setfield(L,-2,"clock");
#ifdef LP_SENSITIVE
    lua_pushcfunction(L,sensitive_gc); lua_setfield(L,-2,"sensitiveGC");
#endif
    return 1;
}
