/* Direct SQLite transaction baseline. Build by transactions.py with pkg-config sqlite3. */
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>
#include <sys/resource.h>
#include <assert.h>
static sqlite3 *db;
static sqlite3_stmt *ins,*upd;
static void sql(const char *s) {
    if(sqlite3_exec(db,s,NULL,NULL,NULL)!=SQLITE_OK) { fprintf(stderr,"%s\n",sqlite3_errmsg(db)); exit(1); }
}
static uint64_t stamp(void) {
    struct timespec t; assert(!clock_gettime(CLOCK_MONOTONIC,&t));
    return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;
}
static int insert(int id) {
    char body[40]; snprintf(body,sizeof body,"record-%08d",id);
    sqlite3_bind_int(ins,1,id); sqlite3_bind_int(ins,2,id%17);
    sqlite3_bind_int64(ins,3,(sqlite3_int64)id*3);
    sqlite3_bind_text(ins,4,body,-1,SQLITE_TRANSIENT);
    int rc=sqlite3_step(ins); sqlite3_reset(ins); sqlite3_clear_bindings(ins);
    return rc;
}
static int update(int id) {
    sqlite3_bind_int(upd,1,id);
    int rc=sqlite3_step(upd); sqlite3_reset(upd); sqlite3_clear_bindings(upd);
    return rc;
}
int main(int argc,char **argv) {
    assert(argc==7);
    const char *path=argv[1],*op=argv[3],*mode=argv[4];
    int n=atoi(argv[5]),chunk=atoi(argv[6]);
    assert(n>0 && chunk>0);
    assert(sqlite3_open(path,&db)==SQLITE_OK);
    sql("PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; PRAGMA cache_size=-64;"
        "CREATE TABLE items(id INTEGER PRIMARY KEY,grp INTEGER,value INTEGER,body TEXT);"
        "CREATE INDEX group_idx ON items(grp)");
    assert(sqlite3_prepare_v2(db,"INSERT INTO items VALUES(?,?,?,?)",-1,&ins,NULL)==SQLITE_OK);
    assert(sqlite3_prepare_v2(db,"UPDATE items SET value=value+1 WHERE id=?",-1,&upd,NULL)==SQLITE_OK);
    int is_update=!strcmp(op,"update"),progressive=!strcmp(mode,"progressive");
    if(is_update) {
        for(int base=0;base<n;base+=25) {
            sql("BEGIN IMMEDIATE");
            for(int i=base+1;i<=n && i<=base+25;i++) assert(insert(i)==SQLITE_DONE);
            sql("COMMIT");
        }
    }
    uint64_t start=stamp();
    int rc=SQLITE_OK,step=progressive?chunk:n;
    for(int base=0;base<n;base+=step) {
        rc=sqlite3_exec(db,"BEGIN IMMEDIATE",NULL,NULL,NULL);
        if(rc!=SQLITE_OK) break;
        for(int i=base+1;i<=n && i<=base+step;i++) {
            rc=is_update?update(i):insert(i);
            if(rc!=SQLITE_DONE) break;
        }
        if(rc==SQLITE_DONE) rc=sqlite3_exec(db,"COMMIT",NULL,NULL,NULL);
        if(rc!=SQLITE_OK) { sqlite3_exec(db,"ROLLBACK",NULL,NULL,NULL); break; }
    }
    uint64_t elapsed=stamp()-start;
    const char *code=rc==SQLITE_OK?"OK":rc==SQLITE_FULL?"CAPACITY":rc==SQLITE_NOMEM?"ALLOCATION":"UNCLASSIFIED";
    if(!strcmp(code,"UNCLASSIFIED")) { fprintf(stderr,"SQLite %d: %s\n",rc,sqlite3_errmsg(db)); return 1; }
    sqlite3_stmt *verify;
    assert(sqlite3_prepare_v2(db,"SELECT id,grp,value,body FROM items ORDER BY id",-1,&verify,NULL)==SQLITE_OK);
    int count=0,changed=0;
    while((rc=sqlite3_step(verify))==SQLITE_ROW) {
        int id=sqlite3_column_int(verify,0); char body[40];
        snprintf(body,sizeof body,"record-%08d",id);
        assert(id>=1 && id<=n && sqlite3_column_int(verify,1)==id%17);
        assert(!strcmp(body,(const char *)sqlite3_column_text(verify,3)));
        sqlite3_int64 delta=sqlite3_column_int64(verify,2)-(sqlite3_int64)id*3;
        assert(delta==0 || (is_update && delta==1));
        changed+=(delta==1); count++;
    }
    assert(rc==SQLITE_DONE);
    assert(strcmp(code,"OK") || (count==n && (!is_update || changed==n)));
    if(strcmp(code,"OK") && !progressive) assert(is_update?(count==n && !changed):count==0);
    sqlite3_finalize(verify); sqlite3_finalize(ins); sqlite3_finalize(upd);
    sqlite3_int64 peak=sqlite3_memory_highwater(0);
    assert(sqlite3_close(db)==SQLITE_OK);
    struct rusage r; assert(!getrusage(RUSAGE_SELF,&r));
    long long rss=r.ru_maxrss;
#ifndef __APPLE__
    rss*=1024;
#endif
    printf("MEM,%lld,0,%lld,0\n",rss,(long long)peak);
    printf("RESULT,%s,%s,%llu,%d,%d,0,0\n",!strcmp(code,"OK")?"ok":"capacity",code,
        (unsigned long long)elapsed,count,changed);
    return 0;
}
