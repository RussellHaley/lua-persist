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

typedef struct {
    const char *path;
    lp_sensitive_session *owner;
    int deny, lock_during_delivery, oom;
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
    assert(operation>=8 && operation<=11);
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
    if (luaL_loadbufferx(L,(const char *)sensitive_bundle,sizeof sensitive_bundle,"trusted","t")) lua_error(L);
    if (host->path) lua_pushstring(L,host->path);
    else {lua_pushcfunction(L,device); lua_call(L,0,1);}
    lua_pushcfunction(L,issue);
    lua_pushinteger(L,1);
    lua_call(L,1,1);
    lua_pushcfunction(L,luaopen_lp_native);
    lua_call(L,0,1);
    lua_pushlightuserdata(L,host);
    lua_pushcclosure(L,live,1);
    lua_pushstring(L,phase);
    lua_call(L,5,results);
}

static int load_session(lua_State *L) {
    Host *host=lua_touserdata(L,1);
    launch(L,host,host->oom?"oom":"session",2);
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
    assert(!clock_gettime(CLOCK_MONOTONIC_RAW,&ts));
    return (uint64_t)ts.tv_sec*1000000000+(uint64_t)ts.tv_nsec;
}

static int profile_compare(const void *a,const void *b) {
    uint64_t x=*(const uint64_t *)a,y=*(const uint64_t *)b;
    return (x>y)-(x<y);
}

static void profile_report(const char *operation,int n,uint64_t *samples) {
    uint64_t total=0;
    for (int i=0;i<n;i++) total+=samples[i];
    qsort(samples,n,sizeof *samples,profile_compare);
    printf("TIME,%s,%d,%llu,%llu,%llu,%llu,%llu\n",operation,n,
        (unsigned long long)total,(unsigned long long)samples[(n-1)/2],
        (unsigned long long)samples[(n*95-1)/100],
        (unsigned long long)samples[(n*99-1)/100],
        (unsigned long long)samples[n-1]);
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
        if (expected==LP_SENSITIVE_OK) assert(result.kind==LP_SENSITIVE_BYTES);
        else not_delivered(&result);
    }
}

static int profile(Host *host,lua_State *outside,int gc) {
    lp_sensitive_session session={0};
    lp_sensitive_options config=options(host,(lp_sensitive_gc)gc);
    lp_sensitive_value argument={.kind=LP_SENSITIVE_INTEGER,.value.integer=1};
    uint64_t samples[1000];
    host->owner=&session;
    samples[0]=profile_now();
    assert(lp_sensitive_open(&session,memory,sizeof memory,&config)==LP_SENSITIVE_OK);
    samples[0]=profile_now()-samples[0];
    profile_report("open",1,samples);
    profile_requests(&session,41,8,&argument,LP_SENSITIVE_DENIED,1000,samples);
    profile_report("deny",1000,samples);
    profile_requests(&session,42,8,&argument,LP_SENSITIVE_OK,1000,samples);
    profile_report("point",1000,samples);
    profile_requests(&session,42,11,&argument,LP_SENSITIVE_OK,100,samples);
    profile_report("update100",100,samples);
    lp_sensitive_usage usage=lp_sensitive_get_usage(&session);
    printf("USAGE,%d,%zu,%zu,%zu,%zu,%zu\n",gc,usage.reserved,usage.live,usage.peak,
        usage.rejected,usage.longest_scan);
    samples[0]=profile_now();
    assert(lp_sensitive_retire(&session,NULL)==LP_SENSITIVE_OK);
    samples[0]=profile_now()-samples[0];
    profile_report("close",1,samples);
    wiped(sizeof memory);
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
        memset(memory,0xa5,sizeof memory);
        assert(lp_sensitive_open(&s,memory+1,sizeof memory-1,&config)==LP_SENSITIVE_INVALID);
        assert(memory[0]==0xa5);
        assert(lp_sensitive_open(&s,memory,sizeof memory,&config)==LP_SENSITIVE_OK);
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
        assert(lp_sensitive_get_usage(&s).live==0 && lp_sensitive_get_usage(&s).reserved==sizeof memory);
        wiped(sizeof memory);
    }

    lp_sensitive_session committed={0};
    lp_sensitive_options committed_config=options(&host,LP_SENSITIVE_INCREMENTAL);
    lp_sensitive_value committed_result;
    lp_sensitive_outcome committed_outcome;
    lp_sensitive_retirement committed_close;
    host.owner=&committed;
    assert(lp_sensitive_open(&committed,memory,sizeof memory,&committed_config)==LP_SENSITIVE_OK);
    host.lock_during_delivery=1;
    assert(lp_sensitive_request(&committed,42,11,&argument,&committed_result,&committed_outcome)==LP_SENSITIVE_DENIED);
    host.lock_during_delivery=0;
    not_delivered(&committed_result);
    assert(committed_outcome.reconcile && committed_outcome.certainty==LP_SENSITIVE_UNKNOWN);
    assert(lp_sensitive_retire(&committed,&committed_close)==LP_SENSITIVE_FAILED);
    assert(committed_close.state_closed && committed_close.reconcile);
    assert(lp_sensitive_retire(&committed,&committed_close)==LP_SENSITIVE_FAILED);
    assert(committed_close.reconcile);
    wiped(sizeof memory);
    lua_pushcfunction(outside,verify_committed);
    lua_pushlightuserdata(outside,&host);
    if (lua_pcall(outside,1,0,0)!=LUA_OK) {
        fprintf(stderr,"verify_committed: %s\n",lua_tostring(outside,-1));
        return 1;
    }

    lp_sensitive_session startup_fault={0};
    lp_sensitive_options config=options(&host,LP_SENSITIVE_INCREMENTAL);
    host.oom=1;
    assert(lp_sensitive_open(&startup_fault,memory,sizeof memory,&config)==LP_SENSITIVE_FAILED);
    lp_sensitive_retirement close;
    assert(lp_sensitive_get_usage(&startup_fault).rejected>0);
    assert(lp_sensitive_retire(&startup_fault,&close)==LP_SENSITIVE_FAILED && close.state_closed && close.reconcile);
    wiped(sizeof memory);
    host.oom=0;
    lp_sensitive_session out_of_memory={0};
    assert(lp_sensitive_open(&out_of_memory,memory,LP_SENSITIVE_MIN_ARENA,&config)==LP_SENSITIVE_FAILED);
    assert(lp_sensitive_retire(&out_of_memory,&close)==LP_SENSITIVE_FAILED && close.state_closed);
    wiped(LP_SENSITIVE_MIN_ARENA);

    /* The owner finalizer after startup OOM frees the single RAM32 owner slot. */
    lp_sensitive_session idle={0};
    assert(lp_sensitive_open(&idle,memory,sizeof memory,&config)==LP_SENSITIVE_OK);
    host.deny=1;
    assert(lp_sensitive_retire(&idle,&close)==LP_SENSITIVE_OK && close.state_closed && close.checked);
    wiped(sizeof memory);
    host.deny=0;

    lp_sensitive_session revoked_key={0};
    assert(lp_sensitive_open(&revoked_key,memory,sizeof memory,&config)==LP_SENSITIVE_OK);
    revoked[0]=1;
    assert(lp_sensitive_retire(&revoked_key,&close)==LP_SENSITIVE_FAILED);
    assert(close.state_closed && close.owner_closed && !close.checked);
    wiped(sizeof memory);
    lua_close(outside);
    revoked[0]=0;
    lp_sensitive_session invalid_result={0};
    assert(lp_sensitive_open(&invalid_result,memory,sizeof memory,&config)==LP_SENSITIVE_OK);
    lp_sensitive_value result;
    lp_sensitive_outcome outcome;
    assert(lp_sensitive_request(&invalid_result,42,9,&argument,&result,&outcome)==LP_SENSITIVE_FAILED);
    not_delivered(&result);
    assert(outcome.reconcile && outcome.certainty==LP_SENSITIVE_UNKNOWN);
    assert(lp_sensitive_retire(&invalid_result,&close)==LP_SENSITIVE_FAILED && close.reconcile);
    wiped(sizeof memory);
    assert(host.delivered==7);
    puts("PASS Sensitive independent session, both GC modes, bounded OOM, output fencing, reconciliation and idle wipe");
    return 0;
}
