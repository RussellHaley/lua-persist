/* Same schema, prepared statements and bindings in direct C and Lua. */
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <assert.h>
extern unsigned long lp_sql_bytes,lp_sql_syncs;
static sqlite3 *db;
static sqlite3_stmt *q[5];
static void check(int rc) {
    if (rc!=SQLITE_OK) { fprintf(stderr,"SQLite %d %s\n",rc,sqlite3_errmsg(db)); exit(1); }
}
static void exec(const char *s) { check(sqlite3_exec(db,s,NULL,NULL,NULL)); }
static void connect_sql(const char *path) {
    sqlite3_hard_heap_limit64(256*1024);
    check(sqlite3_open_v2(path,&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,"phone-prototype"));
    exec("PRAGMA page_size=4096; PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; PRAGMA cache_size=-64;");
}
static void close_sql(void) {
    for(int i=0;i<5;i++){check(sqlite3_finalize(q[i])); q[i]=NULL;}
    check(sqlite3_close(db)); db=NULL;
}
static void init(const char *path) {
    connect_sql(path);
    exec("PRAGMA auto_vacuum=INCREMENTAL; CREATE TABLE setup(i); DROP TABLE setup;");
    close_sql();
}
static void vacuum(const char *path) {
    connect_sql(path);
    exec("PRAGMA incremental_vacuum;");
    close_sql();
}
static void open_direct(const char *path) {
    connect_sql(path);
    exec("CREATE TABLE IF NOT EXISTS msgs(id INTEGER PRIMARY KEY, stamp INTEGER, body BLOB);"
         "CREATE INDEX IF NOT EXISTS idx ON msgs(stamp);");
    const char *sql[]={"BEGIN IMMEDIATE","COMMIT","INSERT INTO msgs VALUES(?1,?1,?2)",
        "DELETE FROM msgs WHERE id=?","SELECT id,body FROM msgs INDEXED BY idx WHERE stamp=?"};
    for(int i=0;i<5;i++) check(sqlite3_prepare_v2(db,sql[i],-1,&q[i],NULL));
}
static void run(int op,int id,const char *body) {
    sqlite3_stmt *s=q[op];
    if (op>=2) check(sqlite3_bind_int(s,1,id));
    if (op==2) check(sqlite3_bind_blob(s,2,body,624,SQLITE_STATIC));
    if (op==4 && body) {
        assert(sqlite3_step(s)==SQLITE_ROW && sqlite3_column_int(s,0)==id);
        assert(sqlite3_column_bytes(s,1)==624 && !memcmp(body,sqlite3_column_blob(s,1),624));
    }
    assert(sqlite3_step(s)==SQLITE_DONE);
    if (op==3) assert(sqlite3_changes(db)==1);
    check(sqlite3_reset(s)); check(sqlite3_clear_bindings(s));
}
#ifdef LUA_BINDING
#include <lua.h>
#include <lauxlib.h>
#include <lmdb.h>
static int sql(lua_State *L) {
    int op=luaL_checkinteger(L,1);
    if (op==5) open_direct(luaL_checkstring(L,2));
    else if (op==6) close_sql();
    else if (op==7) init(luaL_checkstring(L,2));
    else if (op==8) vacuum(luaL_checkstring(L,2));
    else if (op==9) {
        lua_pushinteger(L,lp_sql_bytes);lua_pushinteger(L,lp_sql_syncs);
        lua_pushinteger(L,sqlite3_memory_highwater(1)); return 3;
    } else if (op==10) {
        MDB_env *e=NULL;
        assert(!mdb_env_create(&e));
        assert(!mdb_env_open(e,luaL_checkstring(L,2),MDB_NOSUBDIR|MDB_RDONLY,0600));
        assert(!mdb_env_copy2(e,luaL_checkstring(L,3),MDB_CP_COMPACT));
        mdb_env_close(e);
    } else {
        assert(op>=0 && op<=4);
        const char *s=lua_tostring(L,3);
        if (s) assert(lua_rawlen(L,3)==624);
        run(op,luaL_optinteger(L,2,0),s);
    }
    return 0;
}
extern int luaopen_lp_lmdb(lua_State *);
extern int tree_sample(lua_State *);
void register_compare(lua_State *L) {
    luaL_requiref(L,"lp_lmdb",luaopen_lp_lmdb,0);lua_pop(L,1);
    lua_register(L,"sql",sql);
    lua_register(L,"tree_sample",tree_sample);
}
#else
#include "meter.h"
#include <sys/stat.h>
static char bodies[32][624];
static int length(const char *path) {struct stat s; assert(!stat(path,&s)); return (int)s.st_size;}
static int scattered;
static int keep(int i) {return scattered?i%2==0:i>120 && i<=240;}
int main(int argc,char **argv) {
    assert(argc==5);
    const char *path=argv[1];
    scattered=!strcmp(argv[2],"scattered");
    FILE *f=fopen(argv[3],"rb");assert(f && fread(bodies,624,32,f)==32);fclose(f);
    int inc=!strcmp(argv[4],"vacuum");
    if (inc) init(path);
    open_direct(path);
    for(int i=1;i<=1200;i++){
        if (i%20==1) run(0,0,NULL);
        run(2,i,bodies[i%32]);
        if (!(i%20)) run(1,0,NULL);
    }
    int initial=length(path);
    for(int phase=0;phase<=inc;phase++){
        unsigned long written=lp_sql_bytes,syncs=lp_sql_syncs;
        sqlite3_memory_highwater(1);
        int n=phase?1:60;
        for(int j=0;j<n;j++){
            uint64_t start=stamp();
            if (phase) vacuum(path);
            else {
                run(0,0,NULL);
                for(int i=j*20+1;i<=j*20+20;i++) if (!keep(i)) run(3,i,NULL);
                run(1,0,NULL);
            }
            samples[j]=stamp()-start;
        }
        const char *op=phase?"idle":"delete";
        report(op,n);
        printf("PHASE %s %d %d %lu %lu %lld 0\n",op,initial,length(path),lp_sql_bytes-written,lp_sql_syncs-syncs,sqlite3_memory_highwater(0));
        if (!phase) close_sql();
    }
    memory(0,0,0);
    open_direct(path);
    for(int i=1;i<=1200;i++) run(4,i,keep(i)?bodies[i%32]:NULL);
    close_sql();
    puts("PASS");
}
#endif
