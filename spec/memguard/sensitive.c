/* Host-only, serialized Sensitive session qualification. No public admission. */
#ifdef __NuttX__
#error "host fixture only"
#endif
#include <assert.h>
#include <stddef.h>
#include <sys/resource.h>
#include <lualib.h>
#include "../handoff/fixture.c"
#include "trusted.inc"
#define ARENA_BYTES (1024 * 1024)
#include "bounded.inc"
extern int ram_empty(void), ram_matches(int);

static uint64_t now_ns(void) {
    struct timespec ts;
    assert(!clock_gettime(CLOCK_MONOTONIC,&ts));
    return (uint64_t)ts.tv_sec*1000000000+ts.tv_nsec;
}
static uint64_t pauses[65536], start;
static int tracking, depth, count;
void gc_enter(void) {
    if (tracking && !depth++) start=now_ns();
}
void gc_leave(void) {
    if (tracking && !--depth) {
        assert(count<65536);
        pauses[count++]=now_ns()-start;
    }
}
static int compare(const void *a,const void *b) {
    uint64_t x=*(const uint64_t *)a,y=*(const uint64_t *)b;
    return (x>y)-(x<y);
}
static void *ordinary(void *ctx,void *p,size_t old,size_t n) {
    Arena *a=ctx;
    if (!p) old=0;
    void *result=NULL;
    if (n) {
        result=realloc(p,n);
        if (!result) return NULL;
    } else free(p);
    a->live=a->live-old+n;
    if (a->peak<a->live) a->peak=a->live;
    return result;
}

typedef struct {
    lua_State *L;
    Arena *arena;
    const char *path;
    unsigned generation;
    int seed, bounded, gen, deny_delivery, busy, retiring, ready, quarantined;
    int checked, closed, flags, reconcile, success;
} Session;
static int grant(lua_State *L) {
    Session *s=lua_touserdata(L,lua_upvalueindex(1));
    if (s->deny_delivery && !strcmp(luaL_checkstring(L,1),"delivery"))
        s->generation++;
    lua_pushboolean(L,!s->retiring && s->generation==42);
    return 1;
}
static int bootstrap(lua_State *L) {
    Session *s=lua_touserdata(L,1);
    if (s->gen) lua_gc(L,LUA_GCGEN,0,0);
    else lua_gc(L,LUA_GCINC,0,0,0);
    static const luaL_Reg libs[]={{"_G",luaopen_base},{"table",luaopen_table},
        {"math",luaopen_math},{"string",luaopen_string},{"coroutine",luaopen_coroutine},{NULL,NULL}};
    for (const luaL_Reg *p=libs;p->name;p++) {
        luaL_requiref(L,p->name,p->func,1);
        lua_pop(L,1);
    }
    const char *drop[]={"load","loadfile","dofile","print","warn","collectgarbage",NULL};
    for (int i=0;drop[i];i++) {lua_pushnil(L);lua_setglobal(L,drop[i]);}
    if (luaL_loadbufferx(L,(const char *)trusted,sizeof trusted,"trusted","t")) return lua_error(L);
    if (s->path) lua_pushstring(L,s->path);
    else {lua_pushcfunction(L,device);lua_call(L,0,1);}
    lua_pushcfunction(L,issue);
    lua_pushinteger(L,1);
    lua_call(L,1,1);
    lua_pushvalue(L,1);
    lua_pushcclosure(L,grant,1);
    lua_pushboolean(L,s->seed);
    lua_pushcfunction(L,luaopen_lp_native);
    lua_call(L,0,1);
    lua_call(L,5,s->seed?0:2);
    return s->seed?0:2;
}
static int session_begin(Session *s,Arena *a,size_t fault) {
    if (s->L || s->retiring || s->quarantined || s->generation!=42) return 0;
    s->arena=a;
    if (s->bounded) arena_init(a);
    else a->live=a->peak=a->longest_scan=0;
    a->fail_from=fault;
    lua_State *L=s->L=lua_newstate(s->bounded?arena_alloc:ordinary,a);
    if (!L) return 0;
    lua_pushcfunction(L,bootstrap);
    lua_pushlightuserdata(L,s);
    if (lua_pcall(L,1,s->seed?0:2,0)!=LUA_OK) {
        if (!fault) fputs("trusted initialization failed\n",stderr);
        return 0;
    }
    s->ready=!s->seed;
    return 1;
}
/* One principal, one operation and one record. Return only an approved bit. */
static int request(Session *s,unsigned generation) {
    if (!s->ready || s->busy || s->retiring || generation!=42 || s->generation!=generation) return 0;
    s->busy=1;
    lua_pushvalue(s->L,1);
    int rc=lua_pcall(s->L,0,1,0);
    int ok=rc==LUA_OK && lua_isboolean(s->L,-1) && lua_toboolean(s->L,-1);
    lua_pop(s->L,1);
    s->busy=0;
    if (!ok || s->generation!=generation) s->retiring=1;
    return !s->retiring;
}
static int retire_session(Session *s) {
    s->retiring=1;
    if (s->busy) return 0;
    if (!s->arena) return s->success;
    Arena *a=s->arena;
    lua_State *L=s->L;
    int ok=s->seed;
    if (s->ready) {
        lua_pushvalue(L,2);
        if (lua_pcall(L,0,5,0)==LUA_OK) {
            s->closed=lua_toboolean(L,-4);
            s->checked=lua_toboolean(L,-3);
            s->flags=lua_tointeger(L,-2);
            s->reconcile=lua_toboolean(L,-1);
            ok=lua_toboolean(L,-5) && s->closed && s->checked && !s->flags && !s->reconcile;
        } else s->reconcile=1;
    }
    if (L) lua_close(L);
    s->L=NULL;
    s->ready=0;
    int released=!a->live && ram_empty();
    if (s->bounded) wipe(a,sizeof *a);
    s->arena=NULL;
    s->quarantined=!released || !ok;
    return s->success=!s->quarantined;
}
static void cleared(Arena *a) {
    const unsigned char *p=(const unsigned char *)a;
    for (size_t i=0;i<sizeof *a;i++) assert(!p[i]);
    assert(ram_empty());
}
static int marker(Arena *a) {
    for (size_t i=0;i+16<=ARENA_BYTES;i++)
        if (!memcmp(a->bytes+i,"unique-TEST-1234",16)) return 1;
    return 0;
}
static void check(Arena *a,const char *path) {
    for (int gen=0;gen<=1;gen++) {
        Session s={.bounded=1,.gen=gen,.path=path,.generation=42};
        assert(session_begin(&s,a,0) && !request(&s,41) && request(&s,42));
        assert(marker(a) && ram_matches(0)+ram_matches(1)>0);
        lua_gc(s.L,LUA_GCCOLLECT);
        lua_gc(s.L,LUA_GCCOLLECT);
        assert(!marker(a));
        /* The collector cannot remove a reachable value. */
        lua_pushliteral(s.L,"unique-TEST-1234");
        lua_gc(s.L,LUA_GCCOLLECT);
        assert(marker(a));
        lua_pop(s.L,1);
        for (int i=0;i<1000;i++) assert(request(&s,42));
        assert(!a->rejected);
        s.deny_delivery=1;
        assert(!request(&s,42) && s.generation==43);
        assert(retire_session(&s) && retire_session(&s) && !request(&s,42));
        cleared(a);
    }
    size_t faults[]={1,2,10,100,500,1000};
    for (size_t i=0;i<sizeof faults/sizeof *faults;i++) {
        Session s={.bounded=1,.path=path,.generation=42};
        assert(!session_begin(&s,a,faults[i]) && a->rejected);
        assert(!retire_session(&s) && s.quarantined);
        cleared(a);
    }
    Session s={.bounded=1,.path=path,.generation=42};
    assert(session_begin(&s,a,0));
    a->fail_from=a->attempts+1;
    assert(!request(&s,42) && a->rejected);
    assert(!retire_session(&s) && s.quarantined);
    cleared(a);
    Session io={.bounded=1,.generation=42};
    assert(session_begin(&io,a,0));
    fail_sync=1;
    assert(!retire_session(&io) && io.checked && io.closed && io.flags==1 && io.reconcile);
    assert(!retire_session(&io) && io.quarantined);
    cleared(a);
    Session idle={.bounded=1,.path=path,.generation=42};
    assert(session_begin(&idle,a,0) && request(&idle,42));
    idle.generation++;
    assert(retire_session(&idle));
    cleared(a);
    Session revoked_key={.bounded=1,.path=path,.generation=42};
    assert(session_begin(&revoked_key,a,0) && request(&revoked_key,42));
    revoked[0]=1;
    assert(!request(&revoked_key,42));
    assert(!retire_session(&revoked_key) && !revoked_key.checked && revoked_key.closed);
    cleared(a);
    puts("PASS both collectors, markers, delivery denial, idle retirement, OOM and sync failure");
}
static void measure(Arena *a,const char *path,const char *arm) {
    Session s={.path=path,.generation=42,.bounded=strstr(arm,"arena")!=NULL,.gen=strstr(arm,"gen")!=NULL};
    uint64_t t=now_ns();
    assert(session_begin(&s,a,0));
    uint64_t opened=now_ns();
    tracking=1;
    for (int i=0;i<1000;i++) {
        int ok=request(&s,42);
        if (!ok) fprintf(stderr,"request %d live %zu rejected %zu scans %zu\n",i,a->live,a->rejected,a->longest_scan);
        assert(ok);
    }
    tracking=0;
    uint64_t end=now_ns();
    size_t peak=a->peak,live=a->live,scan=a->longest_scan;
    lua_gc(s.L,LUA_GCCOLLECT);
    lua_gc(s.L,LUA_GCCOLLECT);
    size_t retained=a->live;
    uint64_t close_start=now_ns();
    assert(retire_session(&s));
    uint64_t closed=now_ns();
    assert(!depth && count);
    qsort(pauses,count,sizeof *pauses,compare);
    struct rusage usage;
    assert(!getrusage(RUSAGE_SELF,&usage));
    printf("%.3f %.3f %.3f %zu %zu %zu %zu %d %llu %llu %llu %llu %ld\n",
        (opened-t)/1e3,(end-opened)/1e3,(closed-close_start)/1e3,peak,live,retained,scan,count,
        (unsigned long long)pauses[(count*50-1)/100],(unsigned long long)pauses[(count*95-1)/100],
        (unsigned long long)pauses[(count*99-1)/100],(unsigned long long)pauses[count-1],usage.ru_maxrss);
}
int main(int argc,char **argv) {
    static Arena a;
    assert(argc==2 || argc==3);
    assert(RAND_bytes((unsigned char *)keys,sizeof keys)==1);
    Session seed={.seed=1,.path=argv[1],.generation=42};
    assert(session_begin(&seed,&a,0) && retire_session(&seed));
    if (argc==2) check(&a,argv[1]);
    else measure(&a,argv[1],argv[2]);
    wipe(keys,sizeof keys);
    return 0;
}
