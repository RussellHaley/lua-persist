/* Host-only disposable LPKeyRef provider fixture. No key bytes enter Lua. */
#include <lua.h>
#include <lauxlib.h>
#include <openssl/evp.h>
#include <mbedtls/gcm.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "../native/tree.h"

typedef struct {
    unsigned char key[32];
    EVP_CIPHER *cipher;
    mbedtls_gcm_context gcm;
    uint64_t frames;
    int provider, ready;
} Fixture;
static Fixture fixture;
static void erase(void *p,size_t n) {
    volatile unsigned char *b=p;
    while(n--) *b++=0;
}
static int valid(const LPKeyRef *r) {
    return r->context==&fixture && fixture.ready && r->device==1 &&
        r->profile==1 && r->generation==1 && r->epoch==1;
}
static int frame(const LPKeyRef *r,unsigned char *wire,unsigned char *plain,
                 int seal,int length) {
    if(!valid(r) || length<0 || length>4096) return -1;
    fixture.frames++;
    if(seal) arc4random_buf(wire+16,12);
    unsigned char *tag=wire+32,*text=wire+48;
    if(fixture.provider==2) {
        int rc=seal?
            mbedtls_gcm_crypt_and_tag(&fixture.gcm,MBEDTLS_GCM_ENCRYPT,length,
                wire+16,12,wire,32,plain,text,16,tag):
            mbedtls_gcm_auth_decrypt(&fixture.gcm,length,wire+16,12,wire,32,
                tag,16,text,plain);
        if(rc) erase(plain,length);
        return rc==MBEDTLS_ERR_GCM_AUTH_FAILED?1:rc?-1:0;
    }
    EVP_CIPHER_CTX *ctx=EVP_CIPHER_CTX_new();
    if(!ctx) return -1;
    unsigned char *in=seal?plain:text,*out=seal?text:plain;
    int n=0,tail=0;
    int ok=EVP_CipherInit_ex(ctx,fixture.cipher,NULL,fixture.key,wire+16,seal)==1 &&
        EVP_CipherUpdate(ctx,NULL,&n,wire,32)==1 &&
        EVP_CipherUpdate(ctx,out,&n,in,length)==1 && n==length &&
        (seal || EVP_CIPHER_CTX_ctrl(ctx,EVP_CTRL_GCM_SET_TAG,16,tag)==1);
    int authenticated=ok && EVP_CipherFinal_ex(ctx,out+n,&tail)==1;
    int authfail=!seal && ok && !authenticated;
    ok=authenticated && !tail &&
        (!seal || EVP_CIPHER_CTX_ctrl(ctx,EVP_CTRL_GCM_GET_TAG,16,tag)==1);
    EVP_CIPHER_CTX_free(ctx);
    if(!ok) erase(plain,length);
    return ok?0:authfail?1:-1;
}
static void cleanup(void) {
    if(!fixture.ready) return;
    EVP_CIPHER_free(fixture.cipher);
    mbedtls_gcm_free(&fixture.gcm);
    erase(&fixture,sizeof fixture);
}
static int finalize(lua_State *L) {
    (void)L;
    cleanup();
    return 0;
}
static int key(lua_State *L) {
    const char *name=luaL_checkstring(L,1);
    int provider=!strcmp(name,"openssl")?1:!strcmp(name,"mbedtls")?2:0;
    luaL_argcheck(L,provider,1,"expected openssl or mbedtls");
    if(!fixture.ready) {
        arc4random_buf(fixture.key,sizeof fixture.key);
        mbedtls_gcm_init(&fixture.gcm);
        fixture.provider=provider;
        if(provider==1) fixture.cipher=EVP_CIPHER_fetch(NULL,"AES-256-GCM",NULL);
        int ok=provider==1?fixture.cipher!=NULL:
            mbedtls_gcm_setkey(&fixture.gcm,MBEDTLS_CIPHER_ID_AES,fixture.key,256)==0;
        if(!ok) {
            EVP_CIPHER_free(fixture.cipher);
            mbedtls_gcm_free(&fixture.gcm);
            erase(&fixture,sizeof fixture);
            return luaL_error(L,"provider initialization failed");
        }
        fixture.ready=1;
    }
    if(provider!=fixture.provider) return luaL_error(L,"one provider per process");
    LPKeyRef *r=lua_newuserdatauv(L,sizeof *r,0);
    *r=(LPKeyRef){&fixture,1,1,1,1,valid,frame};
    luaL_newmetatable(L,"lp.key.v1");
    lua_pushboolean(L,0); lua_setfield(L,-2,"__metatable");
    lua_setmetatable(L,-2);
    return 1;
}
static int stats(lua_State *L) {
    lua_newtable(L);
    lua_pushinteger(L,sizeof fixture); lua_setfield(L,-2,"fixture_bytes");
    lua_pushinteger(L,(lua_Integer)fixture.frames); lua_setfield(L,-2,"frames");
    return 1;
}
int luaopen_crypto_provider(lua_State *L) {
    static const luaL_Reg functions[]={{"key",key},{"stats",stats},{NULL,NULL}};
    /* Registry anchor outlives ordinary key/store objects. */
    lua_newuserdatauv(L,1,0);
    lua_newtable(L);
    lua_pushcfunction(L,finalize); lua_setfield(L,-2,"__gc");
    lua_setmetatable(L,-2);
    lua_setfield(L,LUA_REGISTRYINDEX,"crypto_provider.fixture");
    luaL_newlib(L,functions);
    return 1;
}
