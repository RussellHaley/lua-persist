// One prepared read, or a prepared mutation schedule plus a post-reopen check.
#include <inttypes.h>
#include <string.h>
#include <sqlite3.h>
#include "../../workloads/meter.h"

static sqlite3 *db;
static sqlite3_int64 values[512];
static size_t count;

static void check(int rc,int want) {
    if(rc!=want) {
        fprintf(stderr,"SQLite %d: %s\n",rc,db?sqlite3_errmsg(db):"open");
        exit(1);
    }
}
static void open_store(const char *p) {
    check(sqlite3_open_v2(p,&db,SQLITE_OPEN_READWRITE,NULL),SQLITE_OK);
    check(sqlite3_exec(db,"PRAGMA cache_size=32;PRAGMA journal_mode=DELETE;PRAGMA synchronous=FULL",NULL,NULL,NULL),SQLITE_OK);
}
static sqlite3_stmt *prepare(const char *sql) {
    sqlite3_stmt *s=NULL;
    const char *tail=NULL;
    check(sqlite3_prepare_v2(db,sql,-1,&s,&tail),SQLITE_OK);
    assert(s && tail && !*tail);
    return s;
}
static void query(sqlite3_stmt *s) {
    int rc;
    count=0;
    while((rc=sqlite3_step(s))==SQLITE_ROW) {
        for(int j=0;j<sqlite3_column_count(s);j++) {
            assert(count<512 && sqlite3_column_type(s,j)==SQLITE_INTEGER);
            values[count++]=sqlite3_column_int64(s,j);
        }
    }
    check(rc,SQLITE_DONE);
    check(sqlite3_reset(s),SQLITE_OK);
}
static void emit(const char *phase,uint64_t ns) {
    printf("result\t%s\t%" PRIu64 "\t",phase,ns);
    for(size_t i=0;i<count;i++) printf("%s%lld",i?",":"",(long long)values[i]);
    puts("");
    printf("sqlheap\t%lld\n",(long long)sqlite3_memory_highwater(0));
}
static void plan(const char *sql) {
    char *text=sqlite3_mprintf("EXPLAIN QUERY PLAN %s",sql);
    sqlite3_stmt *s=prepare(text);
    int rc;
    while((rc=sqlite3_step(s))==SQLITE_ROW)
        printf("plan\t%s\n",sqlite3_column_text(s,3));
    check(rc,SQLITE_DONE);
    sqlite3_finalize(s);
    sqlite3_free(text);
}
int main(int argc,char **argv) {
    assert(argc>=5 && argc<60);
    check(sqlite3_config(SQLITE_CONFIG_MEMSTATUS,1),SQLITE_OK);
    open_store(argv[1]);
    int trials=atoi(argv[2]);
    const char *op=argv[3], *sql=argv[4];
    if(argc>5) {
        sqlite3_stmt *steps[64];
        int size=0;
        int grouped=strstr(op,"autocommit")==NULL;
        if(grouped) steps[size++]=prepare("BEGIN");
        for(int i=5;i<argc;i++) steps[size++]=prepare(argv[i]);
        if(grouped) steps[size++]=prepare(strstr(op,"rollback")?"ROLLBACK":"COMMIT");
        uint64_t t=stamp();
        for(int i=0;i<size;i++) check(sqlite3_step(steps[i]),SQLITE_DONE);
        uint64_t elapsed=stamp()-t;
        for(int i=0;i<size;i++) check(sqlite3_finalize(steps[i]),SQLITE_OK);
        check(sqlite3_close(db),SQLITE_OK);
        open_store(argv[1]);
        sqlite3_stmt *post=prepare(sql);
        query(post);
        emit("write",elapsed);
        sqlite3_finalize(post);
        plan(argv[5]);
    } else if(!strcmp(op,"page_after")) {
        // Run two ten-row keyset reads, with the last (time,id) of page 1 as cursor.
        int events=strstr(sql,"FROM events ")!=NULL;
        const char *a=events?"SELECT id,startAt FROM events ORDER BY startAt DESC,id DESC LIMIT 10":
                             "SELECT id,stamp FROM readings ORDER BY stamp DESC,id DESC LIMIT 10";
        const char *b=events?"SELECT id,startAt FROM events WHERE (startAt,id)<(?1,?2) ORDER BY startAt DESC,id DESC LIMIT 10":
                             "SELECT id,stamp FROM readings WHERE (stamp,id)<(?1,?2) ORDER BY stamp DESC,id DESC LIMIT 10";
        sqlite3_stmt *pages[]={prepare(a),prepare(b)};
        for(int i=0;i<=trials;i++) {
            count=0;
            uint64_t t=stamp();
            for(int j=0;j<2;j++) {
                int rc;
                sqlite3_int64 last=0;
                while((rc=sqlite3_step(pages[j]))==SQLITE_ROW) {
                    assert(count<20);
                    values[count++]=sqlite3_column_int64(pages[j],0);
                    last=sqlite3_column_int64(pages[j],1);
                }
                check(rc,SQLITE_DONE);
                check(sqlite3_reset(pages[j]),SQLITE_OK);
                if(!j) {
                    assert(count==10);
                    check(sqlite3_bind_int64(pages[1],1,last),SQLITE_OK);
                    check(sqlite3_bind_int64(pages[1],2,values[9]),SQLITE_OK);
                }
            }
            emit(i?"warm":"first",stamp()-t);
        }
        sqlite3_finalize(pages[0]);
        sqlite3_finalize(pages[1]);
        plan(a);
        plan(b);
    } else {
        sqlite3_stmt *s=prepare(sql);
        for(int i=0;i<=trials;i++) {
            uint64_t t=stamp();
            query(s);
            emit(i?"warm":"first",stamp()-t);
        }
        sqlite3_finalize(s);
        plan(sql);
    }
    memory(0,(size_t)sqlite3_memory_highwater(0),0);
    check(sqlite3_close(db),SQLITE_OK);
    return 0;
}
