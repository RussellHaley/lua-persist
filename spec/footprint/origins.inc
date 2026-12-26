/* Diagnostic build only. Attribute reallocations to the block's creator.
 * The bookkeeping prefix is aligned and excluded from reported Lua bytes. */
#include <stddef.h>
#include <string.h>
typedef union { max_align_t alignment; unsigned owner; } Prefix;
static struct {char label[64];size_t live,blocks;} origins[48];
static unsigned owner,used;
unsigned origin(const char *name){
    unsigned old=owner;
    for(unsigned i=0;i<used;i++) if(!strcmp(origins[i].label,name)){owner=i;return old;}
    assert(used<48 && strlen(name)<64);
    owner=used++;
    strcpy(origins[owner].label,name);
    return old;
}
void restore_origin(unsigned i){owner=i;}
static int phase(lua_State *L){origin(luaL_checkstring(L,1));return 0;}
static void *tagged(void *ud,void *ptr,size_t old,size_t n){
    (void)ud;
    Prefix *block=ptr?(Prefix *)ptr-1:NULL;
    unsigned i=block?block->owner:owner;
    size_t prior=block?old:0;
    if(!n){
        if(block){origins[i].blocks--;origins[i].live-=prior;live-=prior;}
        free(block);return NULL;
    }
    Prefix *r=realloc(block,sizeof(Prefix)+n);
    if(!r) return NULL;
    if(!ptr) origins[i].blocks++;
    r->owner=i;origins[i].live=origins[i].live-prior+n;
    live=live-prior+n;
    if(n>prior && active){charge(&total,n-prior);charge(&part,n-prior);}
    return r+1;
}
static void breakdown(void){
    size_t sum=0;
    for(unsigned i=0;i<used;i++){
        printf("OWNER,%s,%zu,%zu\n",origins[i].label,origins[i].live,origins[i].blocks);
        sum+=origins[i].live;
    }
    assert(sum==live);
}
