/* Opt-in STM32U5 laboratory adapter. Single exclusive AES owner. Board
 * integration supplies a configured RNG, working HAL tick and test key. */
#include "stm32u5xx_hal.h"
#include <mbedtls/constant_time.h>
#include <mbedtls/gcm.h>
#include <mbedtls/platform_util.h>
#include <string.h>
extern RNG_HandleTypeDef *lp_board_rng(void);
extern int lp_board_test_key(const char *name,unsigned char key[32]);
enum { TIMEOUT_MS=100 };
static uint32_t word(const unsigned char *b) {
    return (uint32_t)b[0]<<24 | (uint32_t)b[1]<<16 | (uint32_t)b[2]<<8 | b[3];
}
/* Header is 32 bytes followed by the tag. Buffers are word-aligned and
 * padded to a whole word by the frame layer. Discard all output on error. */
static int crypt_frame(int enc,unsigned char *header,unsigned char *in,
        unsigned char *out,int n,const unsigned char *key) {
    CRYP_HandleTypeDef h={0};
    uint32_t words[8],iv[4],tag[4]={0};
    for(int i=0;i<8;i++) words[i]=word(key+4*i);
    for(int i=0;i<3;i++) iv[i]=word(header+16+4*i);
    iv[3]=2;
    h.Instance=AES;
    h.Init.DataType=CRYP_DATATYPE_8B;
    h.Init.KeySize=CRYP_KEYSIZE_256B;
    h.Init.pKey=words;
    h.Init.pInitVect=iv;
    h.Init.Algorithm=CRYP_AES_GCM_GMAC;
    h.Init.Header=(uint32_t *)header;
    h.Init.HeaderSize=32;
    h.Init.DataWidthUnit=CRYP_DATAWIDTHUNIT_BYTE;
    h.Init.HeaderWidthUnit=CRYP_HEADERWIDTHUNIT_BYTE;
    h.Init.KeyIVConfigSkip=CRYP_KEYIVCONFIG_ALWAYS;
    h.Init.KeyMode=CRYP_KEYMODE_NORMAL;
    __HAL_RCC_AES_CLK_ENABLE();
    __HAL_RCC_AES_FORCE_RESET();
    __HAL_RCC_AES_RELEASE_RESET();
    int ok=HAL_CRYP_Init(&h)==HAL_OK &&
        (enc?HAL_CRYP_Encrypt(&h,(uint32_t *)in,n,(uint32_t *)out,TIMEOUT_MS):
             HAL_CRYP_Decrypt(&h,(uint32_t *)in,n,(uint32_t *)out,TIMEOUT_MS))==HAL_OK &&
        HAL_CRYP_GetError(&h)==HAL_CRYP_ERROR_NONE &&
        HAL_CRYPEx_AESGCM_GenerateAuthTAG(&h,tag,TIMEOUT_MS)==HAL_OK &&
        HAL_CRYP_GetError(&h)==HAL_CRYP_ERROR_NONE;
    __HAL_RCC_AES_FORCE_RESET();
    __HAL_RCC_AES_RELEASE_RESET();
    __HAL_RCC_AES_CLK_DISABLE();
    mbedtls_platform_zeroize(words,sizeof words);
    if(ok && enc) memcpy(header+32,tag,16);
    if(ok && !enc) ok=mbedtls_ct_memcmp(header+32,tag,16)==0;
    if(!ok) mbedtls_platform_zeroize(out,(n+3)&~3);
    return ok?0:-1;
}
static int selftest(void) {
    _Alignas(4) unsigned char hdr[48]={0},key[32],input[48],actual[48],expected[48],tag[16];
    for(unsigned i=0;i<32;i++){hdr[i]=i+7;key[i]=i;}
    for(unsigned i=0;i<48;i++) input[i]=47-i;
    mbedtls_gcm_context g;
    mbedtls_gcm_init(&g);
    int ok=!mbedtls_gcm_setkey(&g,MBEDTLS_CIPHER_ID_AES,key,256);
    for(int n=16;n<=33 && ok;n++){
        hdr[27]=(unsigned char)n;
        ok=!mbedtls_gcm_crypt_and_tag(&g,MBEDTLS_GCM_ENCRYPT,n,hdr+16,12,hdr,32,input,expected,16,tag)
            && !crypt_frame(1,hdr,input,actual,n,key)
            && !memcmp(actual,expected,n) && !memcmp(hdr+32,tag,16)
            && !crypt_frame(0,hdr,actual,expected,n,key) && !memcmp(expected,input,n);
        hdr[32]^=1;
        if(ok && !crypt_frame(0,hdr,actual,expected,n,key)) ok=0;
    }
    mbedtls_gcm_free(&g);
    return ok?0:-1;
}
int lp_stm32_open(const char *name,unsigned char key[32]) {
    if(!lp_board_rng() || selftest()) return -1;
    return lp_board_test_key(name,key);
}
int lp_stm32_frame(unsigned char *wire,unsigned char *plain,const unsigned char *key,int enc,int n) {
    if(n<=0 || n>4096) return -1;
    if(enc){
        RNG_HandleTypeDef *rng=lp_board_rng();
        if(!rng) return -1;
        for(int i=0;i<3;i++){
            uint32_t random;
            if(HAL_RNG_GenerateRandomNumber(rng,&random)!=HAL_OK) return -1;
            memcpy(wire+16+4*i,&random,4);
        }
        int rc=crypt_frame(1,wire,plain,wire+48,n,key);
        memset(wire+48+n,0,(-n)&3);
        return rc;
    }
    return crypt_frame(0,wire,wire+48,plain,n,key);
}
