/* Test-only native authority and encrypted store. */
#include <assert.h>
#include <stddef.h>
#include <stdio.h>
#include <lualib.h>
#include "../handoff/fixture.c"
#include "sensitive.h"
#include "sensitive_bundle.inc"

unsigned long lp_sql_bytes, lp_sql_syncs;
enum { REGION_BYTES = 1024*1024 };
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
    assert(operation>=8 && operation<=10);
    if (!argument || argument->kind!=LP_SENSITIVE_INTEGER || argument->value.integer!=1) return 0;
    if (phase==LP_SENSITIVE_DELIVER) {
        assert(candidate && candidate->kind==LP_SENSITIVE_BYTES);
        assert(candidate->value.text.length==strlen("sensitive-probe-12345"));
        assert(!memcmp(candidate->value.text.bytes, "sensitive-probe-12345", candidate->value.text.length));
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

static lp_sensitive_options options(Host *host, lp_sensitive_gc mode) {
    unsigned random_seed;
    assert(RAND_bytes((unsigned char *)&random_seed,sizeof random_seed)==1);
    return (lp_sensitive_options){mode,random_seed,42,host,grant,load_session};
}

static void not_delivered(lp_sensitive_value *result) {
    const unsigned char *p=(const unsigned char *)result;
    for (size_t i=0; i<sizeof *result; i++) assert(!p[i]);
}

int main(int argc,char **argv) {
    assert(argc==2);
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
        assert(lp_sensitive_retire(&s,&close)==LP_SENSITIVE_OK);
        assert(close.state_closed && close.owner_closed && close.checked && !close.reconcile);
        assert(lp_sensitive_retire(&s,&close)==LP_SENSITIVE_OK);
        assert(lp_sensitive_get_usage(&s).live==0 && lp_sensitive_get_usage(&s).reserved==sizeof memory);
        wiped(sizeof memory);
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
    assert(lp_sensitive_retire(&invalid_result,&close)==LP_SENSITIVE_OK);
    wiped(sizeof memory);
    assert(host.delivered==6);
    puts("PASS Sensitive independent session, both GC modes, bounded OOM, output fencing and idle wipe");
    return 0;
}
