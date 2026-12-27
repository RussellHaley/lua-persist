/* Test-only authority. Supplied random test secrets arrive via an inherited
 * pipe. Nothing in this module is linked into the SDK or handset. */
#include "lp_native.c"
#include <unistd.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#ifdef LP_TEST_MBEDTLS
#include <mbedtls/gcm.h>
#endif
static unsigned char keys[3][32];
static int locked,revoked[3];
static unsigned epoch=1;
static int valid(const LPKeyRef *r) {
    return !locked && r->device==7 && r->profile==42 && r->epoch==epoch &&
        r->generation>=1 && r->generation<=3 && !revoked[r->generation-1];
}
static int frame(const LPKeyRef *r,unsigned char *h,unsigned char *plain,int seal,int len) {
    if (!valid(r)) return -1;
#ifdef LP_TEST_MBEDTLS
    /* Test authority only. Match the OpenSSL fixture's per-frame lifetime. */
    mbedtls_gcm_context ctx;
    unsigned char *tag=h+32,*data=h+48;
    int rc=-1;
    mbedtls_gcm_init(&ctx);
    if (!mbedtls_gcm_setkey(&ctx,MBEDTLS_CIPHER_ID_AES,keys[r->generation-1],256) &&
        (!seal || RAND_bytes(h+16,12)==1)) {
        if (seal) {
            if (!mbedtls_gcm_crypt_and_tag(&ctx,MBEDTLS_GCM_ENCRYPT,len,h+16,12,h,32,
                    plain,data,16,tag)) rc=0;
        } else {
            int result=mbedtls_gcm_auth_decrypt(&ctx,len,h+16,12,h,32,tag,16,data,plain);
            rc=result==MBEDTLS_ERR_GCM_AUTH_FAILED?1:result;
        }
    }
    mbedtls_gcm_free(&ctx);
    return rc;
#else
    EVP_CIPHER_CTX *ctx=EVP_CIPHER_CTX_new();
    if (!ctx) return -1;
    unsigned char *tag=h+32,*data=h+48,*out=seal?data:plain;
    int n=0,tail=0;
    int ok=(!seal || RAND_bytes(h+16,12)==1) &&
        EVP_CipherInit_ex(ctx,EVP_aes_256_gcm(),NULL,keys[r->generation-1],h+16,seal)==1 &&
        EVP_CipherUpdate(ctx,NULL,&n,h,32)==1 &&
        EVP_CipherUpdate(ctx,out,&n,seal?plain:data,len)==1 && n==len &&
        (seal || EVP_CIPHER_CTX_ctrl(ctx,EVP_CTRL_GCM_SET_TAG,16,tag)==1);
    int rc=-1;
    if (ok) {
        if (EVP_CipherFinal_ex(ctx,out+n,&tail)!=1) rc=seal?-1:1;
        else if (!tail && (!seal || EVP_CIPHER_CTX_ctrl(ctx,EVP_CTRL_GCM_GET_TAG,16,tag)==1)) rc=0;
    }
    EVP_CIPHER_CTX_free(ctx);
    return rc;
#endif
}
static int issue(lua_State *L) {
    LPKeyRef r={NULL,luaL_optinteger(L,2,7),luaL_optinteger(L,3,42),
        luaL_checkinteger(L,1),epoch,valid,frame};
    lp_push_key(L,&r);
    return 1;
}
static int lock(lua_State *L) {
    locked=lua_toboolean(L,1); epoch++;
    return 0;
}
static int revoke_slot(lua_State *L) {
    int slot=luaL_checkinteger(L,1);
    luaL_argcheck(L,slot>=1 && slot<=3,1,"generation");
    revoked[slot-1]=1;
    return 0;
}
/* Host-only activation journal. The service serializes activation. */
#include <fcntl.h>
#include <stdio.h>
static int active(lua_State *L) {
    int dir=open(luaL_checkstring(L,1),O_RDONLY|O_DIRECTORY);
    int fd=openat(dir,"active",O_RDONLY|O_NOFOLLOW);
    char b;
    if (fd<0 || read(fd,&b,1)!=1 || (b!='1' && b!='2')) return luaL_error(L,"marker");
    close(fd); close(dir);
    lua_pushinteger(L,b-'0');
    return 1;
}
static int mark_active(lua_State *L) {
    int dir=open(luaL_checkstring(L,1),O_RDONLY|O_DIRECTORY);
    char b='0'+luaL_checkinteger(L,2);
    const char *stop=luaL_optstring(L,3,"");
    int fd=openat(dir,"pending",O_WRONLY|O_TRUNC|O_CREAT|O_NOFOLLOW,0600);
    if (fd<0 || write(fd,&b,1)!=1 || fsync(fd) || close(fd)) return luaL_error(L,"prepare");
    if (!strcmp(stop,"prepared")) _exit(83);
    if (renameat(dir,"pending",dir,"active")) return luaL_error(L,"activate");
    if (!strcmp(stop,"activated")) _exit(83);
    if (fsync(dir) || close(dir)) return luaL_error(L,"durability");
    if (!strcmp(stop,"durable")) _exit(83);
    return 0;
}
/* Inject errors through a test partition, never a physical device. */
static unsigned char media[2][32768*512];
static int fail_sync,fail_read;
static int ready(void *ctx) { (void)ctx; return 0; }
static int read_test(void *ctx,uint32_t start,uint32_t n,void *p) {
    if (fail_read || start>=32768 || n>32768-start) return -1;
    memcpy(p,(char *)ctx+start*512,n*512); return 0;
}
static int write_test(void *ctx,uint32_t start,uint32_t n,const void *p) {
    if (start>=32768 || n>32768-start) return -1;
    memcpy((char *)ctx+start*512,p,n*512); return 0;
}
static int flush_test(void *ctx) {
    (void)ctx;
    return fail_sync && --fail_sync==0?-1:0;
}
static int device(lua_State *L) {
    int slot=luaL_optinteger(L,1,1);
    luaL_argcheck(L,slot==1 || slot==2,1,"slot");
    LPDevice d={media[slot-1],0,32768,512,ready,read_test,write_test,flush_test,NULL};
    memset(d.context,0xff,sizeof media[0]);
    LPKeyRef r={NULL,7,42,slot,epoch,valid,frame};
    Tree *t=tree_open_key(NULL,&d,1,"lz4",&r,NULL);
    if (!t) return luaL_error(L,"device");
    tree_close(t);
    lp_push_device(L,&d);
    return 1;
}
static int inject(lua_State *L) {
    fail_sync=luaL_checkinteger(L,1);
    fail_read=lua_toboolean(L,2);
    return 0;
}
int luaopen_lab(lua_State *L) {
    int fd=atoi(getenv("LP_TEST_FD"));
    if (read(fd,keys,sizeof keys)!=(ssize_t)sizeof keys) return luaL_error(L,"fixture pipe");
    close(fd);
    static const luaL_Reg methods[]={{"device",device},{"inject",inject},{"mark",mark_active},{"active",active},{"issue",issue},{"lock",lock},{"revoke",revoke_slot},{NULL,NULL}};
    luaL_newlib(L,methods);
    return 1;
}
