/* Direct SQLite transaction baseline. Build by transactions.py with pkg-config sqlite3. */
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <assert.h>
enum { SAMPLE_LIMIT = 50000 };
static sqlite3 *db;
static sqlite3_stmt *ins,*upd;
static uint64_t samples[SAMPLE_LIMIT];
static void sql(const char *s) {
    if(sqlite3_exec(db,s,NULL,NULL,NULL)!=SQLITE_OK) { fprintf(stderr,"%s\n",sqlite3_errmsg(db)); exit(1); }
}
static uint64_t stamp(clockid_t clock) {
    struct timespec t; assert(!clock_gettime(clock,&t));
    return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;
}
static int compare_samples(const void *a, const void *b) {
    uint64_t first=*(const uint64_t *)a, second=*(const uint64_t *)b;
    return (first>second)-(first<second);
}
static void report_samples(int count) {
    uint64_t total=0;
    for(int i=0;i<count;i++) total+=samples[i];
    qsort(samples,count,sizeof *samples,compare_samples);
    printf("TIME,chunk,%d,%llu,%llu,%llu,%llu,%llu\n",count,
           (unsigned long long)total,(unsigned long long)samples[(count-1)/2],
           (unsigned long long)samples[(count*95-1)/100],(unsigned long long)samples[(count*99-1)/100],
           (unsigned long long)samples[count-1]);
}
static void metric(const char *name, uint64_t value) {
    printf("METRIC,%s,%llu\n",name,(unsigned long long)value);
}
static uint64_t file_bytes(const char *path) {
    struct stat info;
    assert(stat(path,&info)==0);
    return (uint64_t)info.st_size;
}
static int db_status(int op, int reset) {
    int value, high;
    assert(sqlite3_db_status(db,op,&value,&high,reset)==SQLITE_OK);
    return value;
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
static int transaction(int first, int last, int is_update) {
    int rc=sqlite3_exec(db,"BEGIN IMMEDIATE",NULL,NULL,NULL);
    if(rc!=SQLITE_OK) return rc;
    for(int id=first;id<=last;id++) {
        rc=is_update?update(id):insert(id);
        if(rc!=SQLITE_DONE) break;
    }
    if(rc==SQLITE_DONE) rc=sqlite3_exec(db,"COMMIT",NULL,NULL,NULL);
    if(rc!=SQLITE_OK && !sqlite3_get_autocommit(db)) sql("ROLLBACK");
    return rc;
}
int main(int argc,char **argv) {
    assert(argc==7 || (argc==8 && !strcmp(argv[7],"extended")));
    int extended=argc==8;
    const char *path=argv[1],*op=argv[3],*mode=argv[4];
    int n=atoi(argv[5]),chunk=atoi(argv[6]);
    assert(n>0 && chunk>0);
    if(extended) assert(sqlite3_config(SQLITE_CONFIG_MEMSTATUS,1)==SQLITE_OK);
    assert(sqlite3_open(path,&db)==SQLITE_OK);
    const char *seeded=getenv("LP_BENCH_SEEDED");
    int copied=seeded && !strcmp(seeded,"1");
    sql("PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; PRAGMA cache_size=-64");
    if (!copied) sql("CREATE TABLE items(id INTEGER PRIMARY KEY,grp INTEGER,value INTEGER,body TEXT);"
                     "CREATE INDEX group_idx ON items(grp)");
    assert(sqlite3_prepare_v2(db,"INSERT INTO items VALUES(?,?,?,?)",-1,&ins,NULL)==SQLITE_OK);
    assert(sqlite3_prepare_v2(db,"UPDATE items SET value=value+1 WHERE id=?",-1,&upd,NULL)==SQLITE_OK);
    int is_update=!strcmp(op,"update"),progressive=!strcmp(mode,"progressive");
    int seed_only=!strcmp(op,"seed");
    assert(is_update || seed_only || !strcmp(op,"insert"));
    assert(!copied || is_update);
    assert(progressive || !strcmp(mode,"atomic"));
    int rc=SQLITE_OK;
    uint64_t seed_elapsed=0;
    if(seed_only || (is_update && !copied)) {
        uint64_t start=stamp(CLOCK_MONOTONIC), progress=start;
        for(int base=0;base<n;base+=25) {
            int last=base+25<n?base+25:n;
            rc=transaction(base+1,last,0);
            if(rc!=SQLITE_OK) break;
            if(base%2500==0) {
                uint64_t now=stamp(CLOCK_MONOTONIC);
                if(now-progress>5000000000ULL) {
                    fprintf(stderr,"  c seed %d/%d\n",last,n);
                    progress=now;
                }
            }
        }
        seed_elapsed=stamp(CLOCK_MONOTONIC)-start;
    }
    int seed_ok=rc==SQLITE_OK;
    uint64_t elapsed=0;
    if(seed_ok && !seed_only) {
        int step=progressive?chunk:n;
        int total_chunks=(n+step-1)/step;
        int stride=(total_chunks+SAMPLE_LIMIT-1)/SAMPLE_LIMIT;
        int committed=0,count=0;
        uint64_t disk_before=0,cpu_start=0;
        sqlite3_int64 heap_before=0;
        if(extended) {
            disk_before=file_bytes(path);
            heap_before=sqlite3_memory_used();
            db_status(SQLITE_DBSTATUS_CACHE_WRITE,1);
#ifdef SQLITE_DBSTATUS_CACHE_SPILL
            db_status(SQLITE_DBSTATUS_CACHE_SPILL,1);
#endif
            cpu_start=stamp(CLOCK_PROCESS_CPUTIME_ID);
        }
        uint64_t start=stamp(CLOCK_MONOTONIC);
        for(int base=0;base<n;base+=step) {
            int last=base+step<n?base+step:n;
            int sample=extended && progressive && committed%stride==0;
            uint64_t chunk_start=sample?stamp(CLOCK_MONOTONIC):0;
            rc=transaction(base+1,last,is_update);
            if(rc!=SQLITE_OK) break;
            if(sample) samples[count++]=stamp(CLOCK_MONOTONIC)-chunk_start;
            committed++;
        }
        elapsed=stamp(CLOCK_MONOTONIC)-start;
        if(extended) {
            uint64_t cpu_elapsed=stamp(CLOCK_PROCESS_CPUTIME_ID)-cpu_start;
            metric("cpu_ns",cpu_elapsed);
            metric("sqlite_heap_before_bytes",heap_before);
            metric("sqlite_heap_after_bytes",sqlite3_memory_used());
            metric("sqlite_cache_writes",db_status(SQLITE_DBSTATUS_CACHE_WRITE,0));
#ifdef SQLITE_DBSTATUS_CACHE_SPILL
            metric("sqlite_cache_spills",db_status(SQLITE_DBSTATUS_CACHE_SPILL,0));
#endif
            metric("disk_before_bytes",disk_before);
            metric("disk_after_operation_bytes",file_bytes(path));
            if(progressive) {
                metric("chunks_committed",committed);
                metric("chunk_sample_stride",stride);
                if(count>0) report_samples(count);
            }
        }
    }
    const char *code=rc==SQLITE_OK?"OK":rc==SQLITE_FULL?"CAPACITY":rc==SQLITE_NOMEM?"ALLOCATION":"UNCLASSIFIED";
    if(!strcmp(code,"UNCLASSIFIED")) { fprintf(stderr,"SQLite %d: %s\n",rc,sqlite3_errmsg(db)); return 1; }
    uint64_t verify_start=stamp(CLOCK_MONOTONIC);
    sqlite3_stmt *verify;
    assert(sqlite3_prepare_v2(db,"SELECT id,grp,value,body FROM items ORDER BY id",-1,&verify,NULL)==SQLITE_OK);
    int count=0,changed=0;
    while((rc=sqlite3_step(verify))==SQLITE_ROW) {
        int id=sqlite3_column_int(verify,0); char body[40];
        snprintf(body,sizeof body,"record-%08d",id);
        assert(id==count+1 && id<=n && sqlite3_column_int(verify,1)==id%17);
        assert(!strcmp(body,(const char *)sqlite3_column_text(verify,3)));
        sqlite3_int64 delta=sqlite3_column_int64(verify,2)-(sqlite3_int64)id*3;
        assert(delta==0 || (is_update && delta==1));
        changed+=(delta==1); count++;
    }
    assert(rc==SQLITE_DONE);
    assert(strcmp(code,"OK") || (count==n && (!is_update || changed==n)));
    if(!seed_ok) assert(!changed && count<n && count%25==0);
    if(seed_ok && strcmp(code,"OK")) {
        if(is_update) assert(count==n && (progressive || !changed));
        else if(!progressive) assert(count==0);
    }
    sqlite3_finalize(verify);
    printf("PHASE,%llu,%llu\n",(unsigned long long)seed_elapsed,
           (unsigned long long)(stamp(CLOCK_MONOTONIC)-verify_start));
    sqlite3_finalize(ins); sqlite3_finalize(upd);
    sqlite3_int64 peak=sqlite3_memory_highwater(0);
    assert(sqlite3_close(db)==SQLITE_OK);
    struct rusage r; assert(!getrusage(RUSAGE_SELF,&r));
    long long rss=r.ru_maxrss;
#ifndef __APPLE__
    rss*=1024;
#endif
    printf("MEM,%lld,0,%lld,0\n",rss,(long long)peak);
    const char *status=!strcmp(code,"OK")?"ok":seed_ok?"capacity":"seed_capacity";
    printf("RESULT,%s,%s,%llu,%d,%d,0,0\n",status,code,
        (unsigned long long)elapsed,count,changed);
    return 0;
}
