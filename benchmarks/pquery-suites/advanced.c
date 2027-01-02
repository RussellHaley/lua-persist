#include <assert.h>
#include <inttypes.h>
#include <sqlite3.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../workloads/meter.h"

static const char *count_sql =
    "SELECT count(*) FROM messages m WHERE m.unread=1 "
    "AND EXISTS(SELECT 1 FROM contacts c WHERE c.id=m.contactId AND c.city=?1) "
    "AND EXISTS(SELECT 1 FROM accounts a WHERE a.id=m.accountId AND a.enabled=1)";
static const char *page_sql =
    "SELECT m.id,m.timestamp FROM messages m WHERE m.unread=1 "
    "AND m.timestamp BETWEEN ?2 AND ?3 AND (m.timestamp,m.id)<(?4,?5) "
    "AND EXISTS(SELECT 1 FROM contacts c WHERE c.id=m.contactId AND c.city=?1) "
    "AND EXISTS(SELECT 1 FROM accounts a WHERE a.id=m.accountId AND a.enabled=1) "
    "ORDER BY m.timestamp DESC,m.id DESC LIMIT ?6";
static const char *caught_sql =
    "SELECT c.id FROM contacts c WHERE EXISTS(SELECT 1 FROM messages m WHERE m.contactId=c.id) "
    "AND NOT EXISTS(SELECT 1 FROM messages m WHERE m.contactId=c.id AND m.unread=1) ORDER BY c.id";
static const char *orphans_sql =
    "SELECT m.id FROM messages m WHERE NOT EXISTS(SELECT 1 FROM contacts c WHERE c.id=m.contactId) ORDER BY m.id";
static sqlite3 *db;
static sqlite3_stmt *statement;
static const char *query_text;
static const char *operation, *city;
static int low, high, screen, paged, scalar;
static int *ids;
static size_t n, capacity;
static int64_t result;

static void ensure(int status, int expected) {
    if (status != expected) {
        fprintf(stderr,"SQLite status %d, expected %d: %s\n",status,expected,db?sqlite3_errmsg(db):"open");
        exit(1);
    }
}
static void sql(const char *text) {
    ensure(sqlite3_exec(db,text,NULL,NULL,NULL),SQLITE_OK);
}
static void start_db(const char *path) {
    ensure(sqlite3_open_v2(path,&db,SQLITE_OPEN_READWRITE,NULL),SQLITE_OK);
    sql("PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; PRAGMA cache_size=32");
    query_text=paged?page_sql:scalar?count_sql:!strcmp(operation,"caught_up")?caught_sql:orphans_sql;
    if(!strcmp(operation,"joined_inbox"))
        query_text="SELECT m.id,c.id,a.id FROM messages m JOIN contacts c ON c.id=m.contactId "
                   "JOIN accounts a ON a.id=m.accountId WHERE m.unread=1 AND c.city='Common' "
                   "AND a.enabled=1 ORDER BY m.timestamp DESC,m.id DESC LIMIT 20";
    if(!strcmp(operation,"left_history"))
        query_text="SELECT m.id,coalesce(c.id,0) FROM messages m LEFT JOIN contacts c "
                   "ON c.id=m.contactId AND c.city='Rare' ORDER BY m.timestamp DESC,m.id DESC LIMIT 20";
    if(!strcmp(operation,"cross_accounts"))
        query_text="SELECT c.id,a.id FROM contacts c CROSS JOIN accounts a "
                   "WHERE c.city='Common' AND a.enabled=1 ORDER BY c.id,a.id LIMIT 20";
    if(!strcmp(operation,"unread_groups"))
        query_text="SELECT contactId,count(*) FROM messages WHERE unread=1 "
                   "GROUP BY contactId ORDER BY contactId LIMIT 20";
    if(!strcmp(operation,"senders_without_unread"))
        query_text="SELECT contactId FROM messages EXCEPT SELECT contactId FROM messages "
                   "WHERE unread=1 ORDER BY contactId LIMIT 20";
    ensure(sqlite3_prepare_v2(db,query_text,-1,&statement,NULL),SQLITE_OK);
}
static void end_db(void) {
    ensure(sqlite3_finalize(statement),SQLITE_OK);
    ensure(sqlite3_close(db),SQLITE_OK);
}
static void mutate(void) {
    char *changes=sqlite3_mprintf("UPDATE contacts SET city=%Q WHERE id=1;"
                                  "UPDATE accounts SET enabled=0 WHERE id=1;",city);
    assert(changes);
    sql("BEGIN IMMEDIATE");
    sql(changes);
    sql("ROLLBACK");
    sqlite3_stmt *check;
    ensure(sqlite3_prepare_v2(db,"SELECT enabled FROM accounts WHERE id=1",-1,&check,NULL),SQLITE_OK);
    ensure(sqlite3_step(check),SQLITE_ROW);
    assert(sqlite3_column_int(check,0)==1);
    ensure(sqlite3_finalize(check),SQLITE_OK);
    sql("BEGIN IMMEDIATE");
    sql(changes);
    sql("DELETE FROM messages WHERE id=1; COMMIT");
    sqlite3_free(changes);
}
static void append(int id) {
    if(n==capacity) {
        capacity=capacity?capacity*2:128;
        int *grown=realloc(ids,capacity*sizeof *ids);
        assert(grown);
        ids=grown;
    }
    ids[n++]=id;
}
static void query(void) {
    n=0;
    result=0;
    int64_t stamp_after=(int64_t)high+1, id_after=0;
    if(paged) sql("BEGIN");
    for (;;) {
        if (paged || scalar) ensure(sqlite3_bind_text(statement,1,city,-1,SQLITE_STATIC),SQLITE_OK);
        int limit=screen?20:128, returned=0, status;
        if (paged) {
            ensure(sqlite3_bind_int(statement,2,low),SQLITE_OK);
            ensure(sqlite3_bind_int(statement,3,high),SQLITE_OK);
            ensure(sqlite3_bind_int64(statement,4,stamp_after),SQLITE_OK);
            ensure(sqlite3_bind_int64(statement,5,id_after),SQLITE_OK);
            ensure(sqlite3_bind_int(statement,6,limit),SQLITE_OK);
        }
        while((status=sqlite3_step(statement))==SQLITE_ROW) {
            if(scalar) result=sqlite3_column_int64(statement,0);
            else {
                append(sqlite3_column_int(statement,0));
                if(!paged) {
                    for(int k=1;k<sqlite3_column_count(statement);k++)
                        append(sqlite3_column_int(statement,k));
                }
                if(paged) {
                    stamp_after=sqlite3_column_int64(statement,1);
                    id_after=sqlite3_column_int64(statement,0);
                }
            }
            ++returned;
        }
        ensure(status,SQLITE_DONE);
        ensure(sqlite3_reset(statement),SQLITE_OK);
        if(!paged || screen || returned<limit) break;
    }
    if(paged) sql("COMMIT");
}
static void emit(uint64_t elapsed) {
    printf("result\t%" PRIu64 "\t%s\t",elapsed,scalar?"count":"ids");
    if(scalar) printf("%" PRId64,result);
    else for(size_t i=0;i<n;++i) printf("%s%d",i?",":"",ids[i]);
    putchar('\n');
    /* Every timed call materializes a fresh result. */
    free(ids);
    ids=NULL;
    capacity=0;
}
static void explain(void) {
    sqlite3_stmt *plan;
    char *sql_text=sqlite3_mprintf("EXPLAIN QUERY PLAN %s",query_text);
    assert(sql_text);
    ensure(sqlite3_prepare_v2(db,sql_text,-1,&plan,NULL),SQLITE_OK);
    sqlite3_free(sql_text);
    printf("plan");
    int status;
    while((status=sqlite3_step(plan))==SQLITE_ROW)
        printf("\t%s",sqlite3_column_text(plan,3));
    putchar('\n');
    ensure(status,SQLITE_DONE);
    ensure(sqlite3_finalize(plan),SQLITE_OK);
}
int main(int argc, char **argv) {
    (void)report;
    assert(argc==8);
    operation=argv[2]; city=argv[3]; low=atoi(argv[4]); high=atoi(argv[5]);
    int repeats=atoi(argv[6]), reopen=!strcmp(argv[7],"reopen");
    screen=!strcmp(operation,"screen");
    paged=screen || !strcmp(operation,"window");
    scalar=!strcmp(operation,"count") || !strcmp(operation,"after_write");
    start_db(argv[1]);
    if(!strcmp(operation,"after_write")) {
        mutate();
        end_db();
        start_db(argv[1]);
    }
    query();
    emit(0);
    for (int i=0;i<repeats;++i) {
        if(reopen) { end_db(); start_db(argv[1]); }
        uint64_t start=stamp();
        query();
        emit(stamp()-start);
    }
    int hit=0,miss=0,writes=0,unused=0;
    sqlite3_db_status(db,SQLITE_DBSTATUS_CACHE_HIT,&hit,&unused,0);
    sqlite3_db_status(db,SQLITE_DBSTATUS_CACHE_MISS,&miss,&unused,0);
    sqlite3_db_status(db,SQLITE_DBSTATUS_CACHE_WRITE,&writes,&unused,0);
    printf("sqlite\t%d\t%d\t%d\t%s\n",hit,miss,writes,sqlite3_libversion());
    memory(0,(size_t)sqlite3_memory_highwater(0),0);
    explain();
    end_db();
    return 0;
}
