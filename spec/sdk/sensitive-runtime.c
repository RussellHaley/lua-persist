/* Test-only native authority and encrypted store. */
#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <sys/resource.h>
#include <lualib.h>
#include "../handoff/fixture.c"
#include "sensitive.h"
#include "sensitive_bundle.inc"

unsigned long lp_sql_bytes, lp_sql_syncs;
#ifndef LP_SENSITIVE_PROFILE_ARENA
#define LP_SENSITIVE_PROFILE_ARENA (1024*1024)
#endif
enum { REGION_BYTES = LP_SENSITIVE_PROFILE_ARENA };
static _Alignas(max_align_t) unsigned char memory[REGION_BYTES];
static size_t region_bytes=sizeof memory;

typedef struct {
    const char *path;
    lp_sensitive_session *owner;
    int deny, lock_during_delivery, oom, retire_on_gc;
    unsigned delivered;
} Host;

static void wiped(size_t bytes) {
    for (size_t i=0; i<bytes; i++) assert(!memory[i]);
}

static int grant(void *context, lp_sensitive_phase phase, int64_t token,
    uint32_t operation, const lp_sensitive_value *argument, const lp_sensitive_value *candidate) {
    Host *host=context;
    if (host->deny) return -1;
    if (token!=42) return 0;
    if (phase==LP_SENSITIVE_OPEN) return !operation && !candidate && argument->kind==LP_SENSITIVE_NIL;
    assert(operation>=8 && operation<=12);
    if (!argument || argument->kind!=LP_SENSITIVE_INTEGER || argument->value.integer!=1) return 0;
    if (phase==LP_SENSITIVE_DELIVER) {
        assert(candidate && candidate->kind==LP_SENSITIVE_BYTES);
        assert(candidate->value.text.length==strlen("sensitive-probe-12345"));
        assert(!memcmp(candidate->value.text.bytes, "sensitive-probe-12345", candidate->value.text.length) ||
               !memcmp(candidate->value.text.bytes, "sensitive-probe-54321", candidate->value.text.length));
        host->delivered++;
        if (host->lock_during_delivery) {
            assert(lp_sensitive_retire(host->owner,NULL)==LP_SENSITIVE_BUSY);
            assert(host->owner->state);
        }
    } else assert(!candidate);
    return 1;
}

static int live(lua_State *L) {
    Host *host=lua_touserdata(L,lua_upvalueindex(1));
    lua_pushboolean(L,!host->deny);
    return 1;
}

static void launch(lua_State *L, Host *host, const char *phase, int results) {
    lua_pushcfunction(L,luaopen_lp_native);
    lua_call(L,0,1);
    int native=lua_gettop(L);
    sensitive_bundle_load(L,native);
    if (host->path) lua_pushstring(L,host->path);
    else {lua_pushcfunction(L,device); lua_call(L,0,1);}
    lua_pushcfunction(L,issue);
    lua_pushinteger(L,1);
    lua_call(L,1,1);
    lua_pushvalue(L,native);
    lua_remove(L,native);
    lua_pushlightuserdata(L,host);
    lua_pushcclosure(L,live,1);
    lua_pushstring(L,phase);
    lua_call(L,5,results);
}

static int retire_finalizer(lua_State *L) {
    Host *host=lua_touserdata(L,lua_upvalueindex(1));
    assert(host->retire_on_gc==1);
    assert(lp_sensitive_retire(host->owner,NULL)==LP_SENSITIVE_BUSY);
    host->retire_on_gc=2;
    return 0;
}

static int load_session(lua_State *L) {
    Host *host=lua_touserdata(L,1);
    launch(L,host,host->oom?"oom":"session",2);
    if (host->retire_on_gc) {
        lua_newtable(L);
        lua_newtable(L);
        lua_pushlightuserdata(L,host);
        lua_pushcclosure(L,retire_finalizer,1);
        lua_setfield(L,-2,"__gc");
        lua_setmetatable(L,-2);
        lua_pop(L,1);
    }
    return 2;
}

static int seed(lua_State *L) {
    Host *host=lua_touserdata(L,1);
    launch(L,host,"seed",0);
    return 0;
}

static int verify_committed(lua_State *L) {
    Host *host=lua_touserdata(L,1);
    launch(L,host,"verify_committed",0);
    return 0;
}

static int verify_original(lua_State *L) {
    Host *host=lua_touserdata(L,1);
    launch(L,host,"verify_original",0);
    return 0;
}

static lp_sensitive_options options(Host *host, lp_sensitive_gc mode) {
    unsigned random_seed;
    assert(RAND_bytes((unsigned char *)&random_seed,sizeof random_seed)==1);
    return (lp_sensitive_options){mode,random_seed,42,host,grant,load_session};
}

static void not_delivered(lp_sensitive_value *result) {
    const unsigned char *p=(const unsigned char *)result;
    for (size_t i=0; i<sizeof *result; i++) assert(!p[i]);
}

static uint64_t profile_now(void) {
    struct timespec ts;
    assert(!clock_gettime(CLOCK_MONOTONIC,&ts));
    return (uint64_t)ts.tv_sec*1000000000+(uint64_t)ts.tv_nsec;
}

static int profile_compare(const void *a,const void *b) {
    uint64_t x=*(const uint64_t *)a,y=*(const uint64_t *)b;
    return (x>y)-(x<y);
}

static uint64_t profile_cpu(void) {
    struct timespec ts;
    assert(!clock_gettime(CLOCK_PROCESS_CPUTIME_ID,&ts));
    return (uint64_t)ts.tv_sec*1000000000+(uint64_t)ts.tv_nsec;
}

static void profile_report(const char *operation,int n,uint64_t *samples,uint64_t cpu_start) {
    uint64_t cpu=profile_cpu()-cpu_start, total=0;
    for (int i=0;i<n;i++) total+=samples[i];
    qsort(samples,n,sizeof *samples,profile_compare);
    printf("TIME,%s,%d,%llu,%llu,%llu,%llu,%llu,%llu\n",operation,n,
        (unsigned long long)total,(unsigned long long)samples[(n*50+99)/100-1],
        (unsigned long long)samples[(n*95+99)/100-1],
        (unsigned long long)samples[(n*99+99)/100-1],
        (unsigned long long)samples[n-1],(unsigned long long)cpu);
}

static void profile_requests(lp_sensitive_session *s,int64_t token,uint32_t operation,
    const lp_sensitive_value *argument,lp_sensitive_code expected,int n,uint64_t *samples) {
    for (int i=0;i<n;i++) {
        lp_sensitive_value result;
        lp_sensitive_outcome outcome;
        uint64_t start=profile_now();
        lp_sensitive_code code=lp_sensitive_request(s,token,operation,argument,&result,&outcome);
        samples[i]=profile_now()-start;
        if (code!=expected) {
            lp_sensitive_usage usage=lp_sensitive_get_usage(s);
            fprintf(stderr,"profile operation=%u token=%lld iteration=%d code=%d expected=%d certainty=%d reconcile=%d live=%zu peak=%zu rejected=%zu scan=%zu\n",
                operation,(long long)token,i,code,expected,outcome.certainty,outcome.reconcile,
                usage.live,usage.peak,usage.rejected,usage.longest_scan);
        }
        assert(code==expected);
        if (expected==LP_SENSITIVE_OK) {
            const char *want=operation==11 && !(i%2)?"sensitive-probe-54321":"sensitive-probe-12345";
            assert(result.kind==LP_SENSITIVE_BYTES && result.value.text.length==strlen(want));
            assert(!memcmp(result.value.text.bytes,want,strlen(want)));
        }
        else not_delivered(&result);
    }
}

static int profile(Host *host,lua_State *outside,int gc) {
    lp_sensitive_session session={0};
    lp_sensitive_options config=options(host,(lp_sensitive_gc)gc);
    lp_sensitive_value argument={.kind=LP_SENSITIVE_INTEGER,.value.integer=1};
    uint64_t samples[1000];
    host->owner=&session;
    uint64_t cpu_start;
    cpu_start=profile_cpu();
    samples[0]=profile_now();
    assert(lp_sensitive_open(&session,memory,region_bytes,&config)==LP_SENSITIVE_OK);
    samples[0]=profile_now()-samples[0];
    profile_report("open",1,samples,cpu_start);
    cpu_start=profile_cpu();
    profile_requests(&session,41,8,&argument,LP_SENSITIVE_DENIED,1000,samples);
    profile_report("deny",1000,samples,cpu_start);
    cpu_start=profile_cpu();
    profile_requests(&session,42,8,&argument,LP_SENSITIVE_OK,1000,samples);
    profile_report("point",1000,samples,cpu_start);
    cpu_start=profile_cpu();
    profile_requests(&session,42,11,&argument,LP_SENSITIVE_OK,100,samples);
    profile_report("update100",100,samples,cpu_start);
    lp_sensitive_usage usage=lp_sensitive_get_usage(&session);
    printf("USAGE,%d,%zu,%zu,%zu,%zu,%zu,%zu,%zu,%zu,%zu,%zu,%zu\n",gc,
        usage.reserved,usage.live,usage.peak,usage.rejected,usage.longest_scan,
        usage.occupied,usage.peak_occupied,usage.free_bytes,usage.largest_free,
        usage.gc_steps,usage.full_collections);
    cpu_start=profile_cpu();
    samples[0]=profile_now();
    assert(lp_sensitive_retire(&session,NULL)==LP_SENSITIVE_OK);
    samples[0]=profile_now()-samples[0];
    profile_report("close",1,samples,cpu_start);
    wiped(region_bytes);
    lua_pushcfunction(outside,verify_original);
    lua_pushlightuserdata(outside,host);
    if (lua_pcall(outside,1,0,0)!=LUA_OK) {
        fprintf(stderr,"profile verify: %s\n",lua_tostring(outside,-1));
        return 1;
    }
    struct rusage resources;
    assert(!getrusage(RUSAGE_SELF,&resources));
    printf("MEM,%zu,0,0,0\n",resources.ru_maxrss);
    lua_close(outside);
    puts("PASS");
    return 0;
}

int main(int argc,char **argv) {
    const char *budget=getenv("LP_TEST_ARENA_BYTES");
    if (budget) {
        char *end;
        unsigned long bytes=strtoul(budget,&end,10);
        assert(!*end && bytes>=LP_SENSITIVE_MIN_ARENA && bytes<=sizeof memory && bytes%4096==0);
        region_bytes=bytes;
    }
    assert(argc==2 || (argc==4 && !strcmp(argv[2],"profile")));
    assert(RAND_bytes((unsigned char *)keys,sizeof keys)==1);
    Host host={.path=argv[1]};
    lua_State *outside=luaL_newstate();
    assert(outside && !lp_sensitive_gc_mode(outside));
    luaL_openlibs(outside);
    lua_pushboolean(outside,1);
    lua_setglobal(outside,"outside_session");
    lua_pushcfunction(outside,seed);
    lua_pushlightuserdata(outside,&host);
    if (lua_pcall(outside,1,0,0)!=LUA_OK) {
        fprintf(stderr,"seed: %s\n",lua_tostring(outside,-1));
        return 1;
    }
    if (argc==4) return profile(&host,outside,atoi(argv[3]));
    const lp_sensitive_value argument={.kind=LP_SENSITIVE_INTEGER,.value.integer=1};
    for (lp_sensitive_gc mode=LP_SENSITIVE_INCREMENTAL; mode<=LP_SENSITIVE_GENERATIONAL; mode++) {
        lp_sensitive_session s={0};
        lp_sensitive_options config=options(&host,mode);
        lp_sensitive_value result;
        lp_sensitive_outcome outcome;
        lp_sensitive_retirement close;
        host.owner=&s;
        memset(memory,0xa5,region_bytes);
        assert(lp_sensitive_open(&s,memory+1,region_bytes-1,&config)==LP_SENSITIVE_INVALID);
        assert(memory[0]==0xa5);
        assert(lp_sensitive_open(&s,memory,region_bytes,&config)==LP_SENSITIVE_OK);
        assert(s.state!=outside);
        assert(lp_sensitive_get_usage(&s).live>0);
        assert(lp_sensitive_request(&s,41,8,&argument,&result,&outcome)==LP_SENSITIVE_DENIED);
        not_delivered(&result);
        assert(lp_sensitive_request(&s,42,8,&argument,&result,&outcome)==LP_SENSITIVE_OK);
        assert(result.kind==LP_SENSITIVE_BYTES && !memcmp(result.value.text.bytes,"sensitive-probe-12345",21));
        memset(&result,0,sizeof result);
        assert(lp_sensitive_request(&s,42,10,&argument,&result,&outcome)==LP_SENSITIVE_FAILED);
        not_delivered(&result);
        assert(lp_sensitive_get_usage(&s).rejected>0);
        assert(lp_sensitive_request(&s,42,8,&argument,&result,&outcome)==LP_SENSITIVE_OK);
        memset(&result,0,sizeof result);

        host.lock_during_delivery=1;
        assert(lp_sensitive_request(&s,42,8,&argument,&result,&outcome)==LP_SENSITIVE_DENIED);
        host.lock_during_delivery=0;
        not_delivered(&result);
        assert(outcome.reconcile && outcome.certainty==LP_SENSITIVE_UNKNOWN);
        assert(lp_sensitive_retire(&s,&close)==LP_SENSITIVE_FAILED);
        assert(close.state_closed && close.owner_closed && close.checked && close.reconcile);
        assert(lp_sensitive_retire(&s,&close)==LP_SENSITIVE_FAILED && close.reconcile);
        assert(lp_sensitive_get_usage(&s).live==0 && lp_sensitive_get_usage(&s).reserved==region_bytes);
        wiped(region_bytes);
    }

    for (lp_sensitive_gc mode=LP_SENSITIVE_INCREMENTAL; mode<=LP_SENSITIVE_GENERATIONAL; mode++) {
        lp_sensitive_session s={0};
        lp_sensitive_options config=options(&host,mode);
        lp_sensitive_value result;
        lp_sensitive_outcome outcome;
        lp_sensitive_retirement close;
        host.owner=&s;
        assert(lp_sensitive_open(&s,memory,region_bytes,&config)==LP_SENSITIVE_OK);
        assert(lp_sensitive_request(&s,42,12,&argument,&result,&outcome)==LP_SENSITIVE_OK);
        assert(result.kind==LP_SENSITIVE_BYTES && !memcmp(result.value.text.bytes,"sensitive-probe-54321",21));
        memset(&result,0,sizeof result);
        assert(lp_sensitive_request(&s,42,12,&argument,&result,&outcome)==LP_SENSITIVE_OK);
        assert(result.kind==LP_SENSITIVE_BYTES && !memcmp(result.value.text.bytes,"sensitive-probe-12345",21));
        memset(&result,0,sizeof result);

        assert(lp_sensitive_retire(&s,&close)==LP_SENSITIVE_OK);
        assert(close.state_closed && close.owner_closed && close.checked && !close.reconcile);
        wiped(region_bytes);
    }

    /* This sequence used to run out of stack space before the second
     * authority check. The control run omits the oversized allocation. */
    for (lp_sensitive_gc mode=LP_SENSITIVE_INCREMENTAL; mode<=LP_SENSITIVE_GENERATIONAL; mode++) {
        for (int fault=0;fault<=1;fault++) {
            lp_sensitive_session s={0};
            lp_sensitive_options config=options(&host,mode);
            lp_sensitive_value result;
            lp_sensitive_outcome outcome;
            lp_sensitive_retirement close;
            host.owner=&s;
            assert(lp_sensitive_open(&s,memory,region_bytes,&config)==LP_SENSITIVE_OK);
            lp_sensitive_usage start=lp_sensitive_get_usage(&s);
            assert(start.rejected==0);
            assert(start.live && start.live<=start.occupied && start.occupied<=start.peak_occupied);
            assert(start.peak_occupied<=region_bytes && start.largest_free<=start.free_bytes);
            assert(start.occupied+start.free_bytes<=region_bytes);
            assert(lp_sensitive_request(&s,41,8,&argument,&result,&outcome)==LP_SENSITIVE_DENIED);
            not_delivered(&result);
            assert(lp_sensitive_get_usage(&s).gc_steps==start.gc_steps);
            const uint32_t sequence[]={8,fault?10:8,8,12,12};
            for (size_t i=0;i<sizeof sequence/sizeof sequence[0];i++) {
                lp_sensitive_code code=lp_sensitive_request(&s,42,sequence[i],&argument,&result,&outcome);
                if (sequence[i]==10) {
                    assert(code==LP_SENSITIVE_FAILED);
                    not_delivered(&result);
                    lp_sensitive_usage u=lp_sensitive_get_usage(&s);
                    assert(u.rejected>start.rejected && u.last_rejected>region_bytes);
                    assert(u.largest_at_rejection<=u.free_at_rejection && u.free_at_rejection<=region_bytes);
                } else {
                    assert(code==LP_SENSITIVE_OK && result.kind==LP_SENSITIVE_BYTES);
                    assert(result.value.text.length==21);
                    assert(!memcmp(result.value.text.bytes,i==3?"sensitive-probe-54321":"sensitive-probe-12345",21));
                    memset(&result,0,sizeof result);
                }
            }
            lp_sensitive_usage before_lock=lp_sensitive_get_usage(&s);
            if (!fault) assert(before_lock.rejected==0);
            unsigned delivered=host.delivered;
            host.lock_during_delivery=1;
            assert(lp_sensitive_request(&s,42,8,&argument,&result,&outcome)==LP_SENSITIVE_DENIED);
            host.lock_during_delivery=0;
            assert(host.delivered==delivered+1);
            assert(lp_sensitive_get_usage(&s).rejected==before_lock.rejected);
            not_delivered(&result);
            assert(outcome.reconcile && outcome.certainty==LP_SENSITIVE_UNKNOWN);
            assert(lp_sensitive_retire(&s,&close)==LP_SENSITIVE_FAILED);
            assert(close.state_closed && close.owner_closed && close.checked && close.reconcile);
            assert(lp_sensitive_retire(&s,&close)==LP_SENSITIVE_FAILED && close.reconcile);
            assert(lp_sensitive_get_usage(&s).live==0);
            wiped(region_bytes);
            lua_pushcfunction(outside,verify_original);
            lua_pushlightuserdata(outside,&host);
            assert(lua_pcall(outside,1,0,0)==LUA_OK);
        }
    }
    puts("PASS combined Sensitive updates and delivery revocation with and without forced OOM");

    lp_sensitive_session committed={0};
    lp_sensitive_options committed_config=options(&host,LP_SENSITIVE_INCREMENTAL);
    lp_sensitive_value committed_result;
    lp_sensitive_outcome committed_outcome;
    lp_sensitive_retirement committed_close;
    host.owner=&committed;
    assert(lp_sensitive_open(&committed,memory,region_bytes,&committed_config)==LP_SENSITIVE_OK);
    host.lock_during_delivery=1;
    assert(lp_sensitive_request(&committed,42,11,&argument,&committed_result,&committed_outcome)==LP_SENSITIVE_DENIED);
    host.lock_during_delivery=0;
    not_delivered(&committed_result);
    assert(committed_outcome.reconcile && committed_outcome.certainty==LP_SENSITIVE_UNKNOWN);
    assert(lp_sensitive_retire(&committed,&committed_close)==LP_SENSITIVE_FAILED);
    assert(committed_close.state_closed && committed_close.reconcile);
    assert(lp_sensitive_retire(&committed,&committed_close)==LP_SENSITIVE_FAILED);
    assert(committed_close.reconcile);
    wiped(region_bytes);
    lua_pushcfunction(outside,verify_committed);
    lua_pushlightuserdata(outside,&host);
    if (lua_pcall(outside,1,0,0)!=LUA_OK) {
        fprintf(stderr,"verify_committed: %s\n",lua_tostring(outside,-1));
        return 1;
    }

    lp_sensitive_session startup_fault={0};
    lp_sensitive_options config=options(&host,LP_SENSITIVE_INCREMENTAL);
    host.oom=1;
    assert(lp_sensitive_open(&startup_fault,memory,region_bytes,&config)==LP_SENSITIVE_FAILED);
    lp_sensitive_retirement close;
    assert(lp_sensitive_get_usage(&startup_fault).rejected>0);
    assert(lp_sensitive_retire(&startup_fault,&close)==LP_SENSITIVE_FAILED && close.state_closed && close.reconcile);
    wiped(region_bytes);
    host.oom=0;
    lp_sensitive_session out_of_memory={0};
    assert(lp_sensitive_open(&out_of_memory,memory,LP_SENSITIVE_MIN_ARENA,&config)==LP_SENSITIVE_FAILED);
    assert(lp_sensitive_retire(&out_of_memory,&close)==LP_SENSITIVE_FAILED && close.state_closed);
    wiped(LP_SENSITIVE_MIN_ARENA);

    /* The owner finalizer after startup OOM frees the single RAM32 owner slot. */
    lp_sensitive_session idle={0};
    assert(lp_sensitive_open(&idle,memory,region_bytes,&config)==LP_SENSITIVE_OK);
    host.deny=1;
    assert(lp_sensitive_retire(&idle,&close)==LP_SENSITIVE_OK && close.state_closed && close.checked);
    wiped(region_bytes);
    host.deny=0;

    /* A trusted finalizer can retire during protected collection. Its
     * request must fence the session before the host can use it. */
    lp_sensitive_session interrupted={0};
    host.owner=&interrupted;
    host.retire_on_gc=1;
    assert(lp_sensitive_open(&interrupted,memory,region_bytes,&config)==LP_SENSITIVE_DENIED);
    assert(host.retire_on_gc==2);
    assert(lp_sensitive_retire(&interrupted,&close)==LP_SENSITIVE_OK);
    assert(close.state_closed && close.owner_closed && close.checked);
    wiped(region_bytes);
    host.retire_on_gc=0;

    lp_sensitive_session revoked_key={0};
    assert(lp_sensitive_open(&revoked_key,memory,region_bytes,&config)==LP_SENSITIVE_OK);
    revoked[0]=1;
    assert(lp_sensitive_retire(&revoked_key,&close)==LP_SENSITIVE_FAILED);
    assert(close.state_closed && close.owner_closed && !close.checked);
    wiped(region_bytes);
    lua_close(outside);
    revoked[0]=0;
    lp_sensitive_session invalid_result={0};
    assert(lp_sensitive_open(&invalid_result,memory,region_bytes,&config)==LP_SENSITIVE_OK);
    lp_sensitive_value result;
    lp_sensitive_outcome outcome;
    assert(lp_sensitive_request(&invalid_result,42,9,&argument,&result,&outcome)==LP_SENSITIVE_FAILED);
    not_delivered(&result);
    assert(outcome.reconcile && outcome.certainty==LP_SENSITIVE_UNKNOWN);
    assert(lp_sensitive_retire(&invalid_result,&close)==LP_SENSITIVE_FAILED && close.reconcile);
    wiped(region_bytes);
    assert(host.delivered==33);
    puts("PASS Sensitive independent session, both GC modes, restricted bulk and jobs, bounded OOM, output fencing, reconciliation and idle wipe");
    return 0;
}
