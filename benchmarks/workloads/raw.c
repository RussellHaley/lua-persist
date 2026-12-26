/* Identical prepared SQL and connection settings for C and Lua. */
#include <sqlite3.h>
#include <assert.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
static sqlite3 *db;
enum {BEGIN,COMMIT,CONTACT,MESSAGE,JOB,PUSH,HEAD,ACK,POP,GET,PHONE,LATEST,UPDATE,
      NCONTACT,NMSG,NJOB,NACK,NQUEUE,READS,PEERS,REMOVE,READTX,NTOTAL};
static const char *sql[NTOTAL]={
    "BEGIN IMMEDIATE","COMMIT",
    "INSERT INTO contacts VALUES(?,?,?)","INSERT INTO messages VALUES(?,?,?,?,0)",
    "INSERT INTO jobs VALUES(?,?,'refresh')",
    "INSERT INTO pending VALUES(?,?)",
    "SELECT id,n FROM pending ORDER BY id LIMIT 1",
    "INSERT INTO receipts VALUES(?,?)","DELETE FROM pending WHERE id=?",
    "SELECT id,stamp,peer,body,flag FROM messages WHERE id=?",
    "SELECT id,phone,name FROM contacts WHERE phone=? LIMIT 1",
    "SELECT id,stamp,peer,body,flag FROM messages ORDER BY stamp DESC,id DESC LIMIT 20",
    "UPDATE messages SET flag=1 WHERE id=?",
    "SELECT count(*) AS n FROM contacts","SELECT count(*) AS n FROM messages",
    "SELECT count(*) AS n FROM jobs","SELECT count(*) AS n,sum(n) AS total FROM receipts",
    "SELECT count(*) AS n FROM pending","SELECT count(*) AS n FROM messages WHERE flag=1",
    "SELECT peer FROM messages ORDER BY stamp DESC,id DESC LIMIT 20",
    "DELETE FROM messages WHERE id=?", "BEGIN"
};
static sqlite3_stmt *stmt[NTOTAL];
static void check(int rc) {
    if(rc!=SQLITE_OK){ fprintf(stderr,"SQL %d: %s\n",rc,sqlite3_errmsg(db)); exit(1); }
}
static void connect_db(const char *path) {
    sqlite3_hard_heap_limit64(256*1024);
    check(sqlite3_open_v2(path,&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,NULL));
    check(sqlite3_exec(db,"PRAGMA page_size=4096; PRAGMA journal_mode=DELETE;"
        "PRAGMA synchronous=FULL; PRAGMA cache_size=-64;"
        "CREATE TABLE IF NOT EXISTS contacts(id INTEGER PRIMARY KEY,phone INTEGER,name TEXT);"
        "CREATE INDEX IF NOT EXISTS phone_idx ON contacts(phone);"
        "CREATE TABLE IF NOT EXISTS messages(id INTEGER PRIMARY KEY,stamp INTEGER,peer INTEGER,body TEXT,flag INTEGER);"
        "CREATE INDEX IF NOT EXISTS time_idx ON messages(stamp);"
        "CREATE TABLE IF NOT EXISTS jobs(id INTEGER PRIMARY KEY,source INTEGER,kind TEXT);"
        "CREATE TABLE IF NOT EXISTS pending(id INTEGER PRIMARY KEY,n INTEGER);"
        "CREATE TABLE IF NOT EXISTS receipts(id INTEGER PRIMARY KEY,n INTEGER);",NULL,NULL,NULL));
    for(int i=0;i<NTOTAL;i++) check(sqlite3_prepare_v2(db,sql[i],-1,&stmt[i],NULL));
}
static void disconnect_db(void) {
    for(int i=0;i<NTOTAL;i++) check(sqlite3_finalize(stmt[i]));
    check(sqlite3_close(db)); db=NULL;
}
static void done(int op) {
    assert(sqlite3_step(stmt[op])==SQLITE_DONE);
    check(sqlite3_reset(stmt[op]));
    check(sqlite3_clear_bindings(stmt[op]));
}
#ifdef LUA_BINDING
#include <lua.h>
#include <lauxlib.h>
static int start(lua_State *L) { connect_db(luaL_checkstring(L,1)); return 0; }
static int stop(lua_State *L) { (void)L; disconnect_db(); return 0; }
static int high(lua_State *L) { lua_pushinteger(L,sqlite3_memory_highwater(0)); return 1; }
static int run(lua_State *L) {
    int op=luaL_checkinteger(L,1);
    assert(op>=0 && op<NTOTAL);
    sqlite3_stmt *s=stmt[op];
    assert(sqlite3_bind_parameter_count(s)==lua_gettop(L)-1);
    for(int i=2;i<=lua_gettop(L);i++) {
        if(lua_isinteger(L,i)) check(sqlite3_bind_int64(s,i-1,lua_tointeger(L,i)));
        else check(sqlite3_bind_text(s,i-1,luaL_checkstring(L,i),-1,SQLITE_TRANSIENT));
    }
    int cols=sqlite3_column_count(s);
    if(!cols) {done(op); return 0;}
    int n=0;
    if(op==LATEST || op==PEERS) lua_createtable(L,20,0);
    while(1) {
        int rc=sqlite3_step(s);
        if(rc==SQLITE_DONE) break;
        assert(rc==SQLITE_ROW);
        if(op==PEERS){lua_pushinteger(L,sqlite3_column_int(s,0)); lua_rawseti(L,-2,++n);continue;}
        lua_createtable(L,0,cols);
        for(int i=0;i<cols;i++) {
            if(sqlite3_column_type(s,i)==SQLITE_TEXT)
                lua_pushstring(L,(const char *)sqlite3_column_text(s,i));
            else if(i==4) lua_pushboolean(L,sqlite3_column_int(s,i));
            else lua_pushinteger(L,sqlite3_column_int64(s,i));
            lua_setfield(L,-2,i==4?"read":sqlite3_column_name(s,i));
        }
        n++;
        if(op==LATEST) lua_rawseti(L,-2,n);
    }
    check(sqlite3_reset(s)); check(sqlite3_clear_bindings(s));
    assert(op==LATEST || op==PEERS || n==1 || (op==GET && n==0)); if(!n && op==GET) lua_pushnil(L);
    return 1;
}
int luaopen_direct(lua_State *L) {
    const luaL_Reg f[]={{"open",start},{"close",stop},{"run",run},{"heap",high},{NULL,NULL}};
    luaL_newlib(L,f); return 1;
}
#else
#include "meter.h"
static int nc,nm,nj;
static char bodies[64][97];
static void num(int op,int i,int v){ check(sqlite3_bind_int(stmt[op],i,v)); }
static void str(int op,int i,const char *v){ check(sqlite3_bind_text(stmt[op],i,v,-1,SQLITE_TRANSIENT)); }
static int col(int op,int i){ return sqlite3_column_int(stmt[op],i); }
static void row(int op){ assert(sqlite3_step(stmt[op])==SQLITE_ROW); }
static void react(void) {
    done(BEGIN); row(HEAD);
    int id=col(HEAD,0),n=col(HEAD,1);
    done(HEAD);
    num(ACK,1,id); num(ACK,2,n); done(ACK);
    num(POP,1,id); done(POP); done(COMMIT);
}
static void enqueue(int id,int n) { num(PUSH,1,id);num(PUSH,2,n);done(PUSH); }
static void seed(int op,int i) {
    done(BEGIN);
    for(int id=(i-1)*25+1;id<=i*25;id++) {
        num(op,1,id);
        if(op==CONTACT) {
            char name[40]; snprintf(name,sizeof name,"Person %d",id);
            num(op,2,1000000+id);str(op,3,name);
        } else if(op==MESSAGE) {
            num(op,2,id);num(op,3,id%nc);str(op,4,bodies[id%64]);
        } else num(op,2,id);
        done(op);
    }
    if(op==JOB) enqueue(i*25,25);
    done(COMMIT);
    if(op==JOB) react();
}
typedef struct { int id,stamp,peer,flag; char body[97]; } Message;
static void read_message(int op,Message *r,int expected) {
    row(op);
    r->id=col(op,0);r->stamp=col(op,1);r->peer=col(op,2);r->flag=col(op,4);
    assert(sqlite3_column_bytes(stmt[op],3)==96);
    memcpy(r->body,sqlite3_column_text(stmt[op],3),97);
    assert(r->id==expected && r->stamp==expected && r->peer==expected%nc && !r->flag && !strcmp(r->body,bodies[expected%64]));
}
static uint32_t state=73421;
static void sample(int op,int i) {
    Message records[20];
    if(op==CONTACT || op==MESSAGE || op==JOB) seed(op,i);
    else if(op==-1) {
        state=state*1664525u+1013904223u;
        int k=1+(int)(((uint64_t)state*nm)>>32);
        num(GET,1,k);read_message(GET,records,k);done(GET);
    } else if(op==GET) {
        int k=1+i*7919%nm;
        num(GET,1,k);read_message(GET,records,k);done(GET);
    } else if(op==PHONE) {
        int k=1+i*89%nc; char name[40];
        snprintf(name,sizeof name,"Person %d",k);
        num(PHONE,1,1000000+k);row(PHONE);
        assert(col(PHONE,0)==k && col(PHONE,1)==1000000+k &&
               !strcmp(name,(const char *)sqlite3_column_text(stmt[PHONE],2))); done(PHONE);
    } else if(op==LATEST) {
        for(int k=0;k<20;k++) read_message(LATEST,&records[k],nm-k);
        done(LATEST);
    } else if(op==PEERS) {
        for(int k=0;k<20;k++){row(PEERS);assert(col(PEERS,0)==(nm-k)%nc);}
        done(PEERS);
    } else if(op==UPDATE) {
        done(BEGIN);num(UPDATE,1,1+i*97%nm);done(UPDATE);done(COMMIT);
    } else if(op==PUSH) {
        done(BEGIN);num(JOB,1,nj+i);num(JOB,2,i);done(JOB);enqueue(nj+i,1);done(COMMIT);
    } else react();
}
static void timed(const char *name,int op,int n) {
    for(int i=1;i<=n;i++) {
        uint64_t a=stamp();
        sample(op,i);
        samples[i-1]=stamp()-a;
    }
    report(name,n);
}
static void verify(int op,int n){
    row(op);assert(col(op,0)==n);
    if(op==NACK) assert(col(op,1)==nj+50);
    done(op);
}
#include "crud.inc"
int main(int argc,char **argv) {
    assert(argc==4);
    int large=!strcmp(argv[2],"large");
    nc=large?10000:1000; nm=nc*10; nj=large?100000:1000;
    if(!strcmp(argv[2],"small")) { nc=100;nm=1000;nj=100; }
    if(!strcmp(argv[2],"million")) nm=1000000;
    FILE *f=fopen(argv[3],"rb"); assert(f);
    for(int i=0;i<64;i++) assert(fread(bodies[i],1,96,f)==96);
    fclose(f);
    connect_db(argv[1]);
    timed("contacts",CONTACT,nc/25);timed("messages",MESSAGE,nm/25);timed("jobs",JOB,nj/25);
    disconnect_db();connect_db(argv[1]);
    timed("get",GET,500);timed("phone",PHONE,300);timed("latest20",LATEST,100);
    timed("peers20",PEERS,100);timed("random",-1,4000);windows();timed("update",UPDATE,100);timed("enqueue",PUSH,50);
    disconnect_db();connect_db(argv[1]);verify(NQUEUE,50);
    timed("react",ACK,50);
    disconnect_db();connect_db(argv[1]);
    crud(argv[1],1,1,100,"1");
    crud(argv[1],20,20,10,"20");
    crud(argv[1],100,25,3,"100");
    crud(argv[1],100,1,3,"100serial");
    crud(argv[1],1000,25,1,"1000");
    memory(0,sqlite3_memory_highwater(0),0);
    verify(NCONTACT,nc);verify(NMSG,nm);verify(NJOB,nj+50);verify(NQUEUE,0);
    verify(NACK,nj/25+50);verify(READS,100);
    disconnect_db();puts("PASS");
    return 0;
}
#endif
