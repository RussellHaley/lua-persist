#include "meter.h"
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
int luaopen_lp_native(lua_State *);
typedef struct {
    size_t peak,growth,requests,bin[5];
    uint64_t cpu,wall,worst;
    unsigned pauses;
} Stats;
static Stats total,part;
static size_t live;
static uint64_t pauses[131072],cpu_start,wall_start;
static int active;
static uint64_t thread_ns(void){
    struct timespec t;
    assert(!clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t));
    return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;
}
void profile_enter(void){
    if(!active) return;
    cpu_start=thread_ns();wall_start=stamp();
}
static void gc_record(Stats *s,uint64_t wall,uint64_t cpu){
    s->cpu+=cpu;s->wall+=wall;
    if(wall>s->worst) s->worst=wall;
    s->pauses++;
}
void profile_leave(void){
    if(!active) return;
    uint64_t wall=stamp()-wall_start,cpu=thread_ns()-cpu_start;
    assert(total.pauses<sizeof pauses/sizeof *pauses);
    pauses[total.pauses]=wall;
    gc_record(&part,wall,cpu);gc_record(&total,wall,cpu);
}
static void charge(Stats *s,size_t n) {
    if(live>s->peak) s->peak=live;
    s->requests++;s->growth+=n;
    s->bin[n<=32?0:n<=64?1:n<=128?2:n<=512?3:4]++;
}
static void *track(void *ud,void *p,size_t old,size_t n){
    (void)ud;
    size_t prior=p?old:0;
    if(!n){live-=prior;free(p);return NULL;}
    void *r=realloc(p,n);
    if(r){
        live=live-prior+n;
        if(n>prior && active){charge(&total,n-prior);charge(&part,n-prior);}
    }
    return r;
}
static int clock_ns(lua_State *L){lua_pushinteger(L,stamp());return 1;}
static int record(lua_State *L){
    int i=luaL_checkinteger(L,1);assert(i>0 && i<=4000);
    samples[i-1]=luaL_checkinteger(L,2);return 0;
}
static void emit(const char *name,Stats *s,uint64_t p95){
    printf("ALLOC,%s,%zu,%zu,%zu,%zu,%zu,%zu,%zu,%zu,%zu,%u,%llu,%llu,%llu,%llu\n",
        name,s->growth,s->requests,s->bin[0],s->bin[1],s->bin[2],s->bin[3],s->bin[4],s->peak,live,
        s->pauses,(unsigned long long)s->cpu,(unsigned long long)s->wall,
        (unsigned long long)p95,(unsigned long long)s->worst);
}
static int start(lua_State *L){(void)L;part=(Stats){.peak=live};return 0;}
static int finish(lua_State *L){
    const char *name=luaL_checkstring(L,1);
    uint64_t *set=pauses+total.pauses-part.pauses;
    qsort(set,part.pauses,sizeof *set,cmp_time);
    report(name,luaL_checkinteger(L,2));
    emit(name,&part,part.pauses?set[(part.pauses*95-1)/100]:0);
    return 0;
}
static int usage(lua_State *L){
    active=0;
    qsort(pauses,total.pauses,sizeof *pauses,cmp_time);
    emit("all",&total,total.pauses?pauses[(total.pauses*95-1)/100]:0);
    memory(total.peak,0,luaL_optinteger(L,2,0));
    lua_gc(L,LUA_GCCOLLECT);lua_gc(L,LUA_GCCOLLECT);
    printf("KEPT,%zu\n",live);
    return 0;
}
int main(int argc,char **argv) {
    assert(argc>=3);active=1;
    lua_State *L=lua_newstate(track,NULL);
    assert(L);luaL_openlibs(L);
    luaL_requiref(L,"lp_native",luaopen_lp_native,0);lua_pop(L,1);
    lua_register(L,"clock_ns",clock_ns);lua_register(L,"record_time",record);
    lua_register(L,"begin_sample",start);lua_register(L,"finish_time",finish);lua_register(L,"usage",usage);
    lua_createtable(L,argc,0);
    for(int i=1;i<argc;i++){lua_pushstring(L,argv[i]);lua_rawseti(L,-2,i-1);}
    lua_setglobal(L,"arg");
    int rc=luaL_dofile(L,argv[1]);
    if(rc) fprintf(stderr,"%s\n",lua_tostring(L,-1));
    lua_close(L);assert(!live);return rc?1:0;
}
