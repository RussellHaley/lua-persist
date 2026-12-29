/* Optional physical frame layer. Called only by the single tree owner.
 * Two fixed descriptor slots, then contiguous runs of 256-byte file or 512-byte device sectors.
 * The first sector state stores run length in high bits, role in low bits.
 * Prepared dirty nodes have virtual IDs outside this physical address space.
 */
#ifdef LP_WRITE_TRACE
#include <stdio.h>
#endif
enum { HDR=48, BUFFER=PS+512, PACK=1, PREFIX, LZ4_PAGE, ZSTD_PAGE };
#ifdef LP_STM32_LAB
extern int lp_stm32_open(const char *,unsigned char *);
extern int lp_stm32_frame(unsigned char *,unsigned char *,const unsigned char *,int,int);
#endif
#if defined(__ARM_FEATURE_SIMD32)
#include <arm_acle.h>
#endif
#if defined(LP_HOST_TRANSFORMS) && !defined(LP_HOST_MBED) && defined(OPENSSL_VERSION_MAJOR) && OPENSSL_VERSION_MAJOR>=3 && !defined(LIBRESSL_VERSION_NUMBER)
#define LP_FETCHED_GCM 1
#endif
#ifdef LP_INTERNAL_RAM32
typedef struct SpillBuffer SpillBuffer;
#endif
typedef struct Frames {
    unsigned method;
    int sealed;
    LPKeyRef ref;
    unsigned char wire[BUFFER],plain[PS],scratch[PS],key[32];
    void *lz;
#ifdef LP_INTERNAL_RAM32
    SpillBuffer *spills;
#endif
#ifdef LP_FETCHED_GCM
    EVP_CIPHER *cipher;
#endif
#if defined(LP_MBED_SIM) || defined(LP_HOST_MBED)
    mbedtls_gcm_context gcm;
#endif
#ifdef LP_HOST_TRANSFORMS
    ZSTD_CCtx *zc;
    ZSTD_DCtx *zd;
#endif
} Frames;

static void frames_free(Tree *t,Frames *f) {
    if (!f) return;
#ifdef LP_FETCHED_GCM
    EVP_CIPHER_free(f->cipher);
#endif
    if (f->lz) { wipe(f->lz,LZ4_sizeofState()); tree_free(t,LP_TRANSFORM,f->lz,LZ4_sizeofState()); }
#ifdef LP_HOST_TRANSFORMS
    ZSTD_freeCCtx(f->zc); ZSTD_freeDCtx(f->zd);
#endif
#if defined(LP_MBED_SIM) || defined(LP_HOST_MBED)
    mbedtls_gcm_free(&f->gcm);
#endif
    wipe(f,sizeof *f); tree_free(t,LP_TRANSFORM,f,sizeof *f);
}
static Frames *frames_open(Tree *t,const char *method,const char *keyfile,const LPKeyRef *ref) {
    Frames *f=tree_alloc(t,LP_TRANSFORM,sizeof *f);
    if (!f) return NULL;
#if defined(LP_MBED_SIM) || defined(LP_HOST_MBED)
    mbedtls_gcm_init(&f->gcm);
#endif
    if (!method || !strcmp(method,"pack")) f->method=PACK;
    else if (!strcmp(method,"prefix")) f->method=PREFIX;
    else if (!strcmp(method,"lz4")) {
        f->method=LZ4_PAGE;
        f->lz=tree_alloc(t,LP_TRANSFORM,LZ4_sizeofState());
        if (!f->lz) goto fail;
    }
#ifdef LP_HOST_TRANSFORMS
    else if (!strcmp(method,"zstd")) {
        f->method=ZSTD_PAGE;
        f->zc=ZSTD_createCCtx(); f->zd=ZSTD_createDCtx();
        if (!f->zc || !f->zd) goto fail;
    }
#endif
    else goto fail;
    if (ref) {
        if (!ref->valid || !ref->frame || ref->valid(ref)!=1) goto fail;
        f->ref=*ref;
        f->sealed=1;
    } else if (keyfile) {
#ifdef LP_HOST_TRANSFORMS
        /* Host experiment only. One fresh random key file per synthetic DB. */
        int fd=open(keyfile,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
        if (fd<0) goto fail;
        struct stat st;
        int ok=!fstat(fd,&st) && S_ISREG(st.st_mode) && st.st_size==32 &&
            st.st_uid==geteuid() && !(st.st_mode&077) && read(fd,f->key,32)==32;
        close(fd);
        if (!ok) goto fail;
#ifdef LP_FETCHED_GCM
        /* This provider descriptor has no per-frame key or nonce state. */
        f->cipher=EVP_CIPHER_fetch(NULL,"AES-256-GCM",NULL);
        if (!f->cipher) goto fail;
#endif
#ifdef LP_HOST_MBED
        if (mbedtls_gcm_setkey(&f->gcm,MBEDTLS_CIPHER_ID_AES,f->key,256)) goto fail;
#endif
        f->sealed=1;
#elif defined(LP_MBED_SIM) && defined(CONFIG_ARCH_SIM) && defined(CONFIG_HOST_MACOS)
        /* Disposable isolated hostfs mount only, provisioned by the harness. */
        if (strcmp(keyfile,"/data/test.key")) goto fail;
        int fd=open(keyfile,O_RDONLY);
        if (fd<0) goto fail;
        unsigned char extra;
        int ok=read(fd,f->key,32)==32 && read(fd,&extra,1)==0;
        close(fd);
        if (!ok || mbedtls_gcm_setkey(&f->gcm,MBEDTLS_CIPHER_ID_AES,f->key,256)) goto fail;
        f->sealed=1;
#elif defined(LP_STM32_LAB)
        if(lp_stm32_open(keyfile,f->key)) goto fail;
        f->sealed=1;
#else
        goto fail;
#endif
    }
    return f;
fail:
    frames_free(t,f);
    return NULL;
}
static unsigned workspace(Frames *f) {
    unsigned bytes=sizeof *f;
    if (f->lz) bytes+=LZ4_sizeofState();
#ifdef LP_HOST_TRANSFORMS
    if (f->zc) bytes+=ZSTD_sizeof_CCtx(f->zc)+ZSTD_sizeof_DCtx(f->zd);
#endif
    return bytes;
}
static int protect(Frames *f,int enc,int length) {
    if (f->ref.frame) {
        int rc=f->ref.valid(&f->ref)==1?
            f->ref.frame(&f->ref,f->wire,f->plain,enc,length):-1;
        if (rc) wipe(f->plain,sizeof f->plain);
        return rc;
    }
#if defined(LP_HOST_MBED)
    unsigned char *h=f->wire,*tag=h+32,*text=h+HDR;
    if (enc) {
        if (RAND_bytes(h+16,12)!=1) return -1;
        return mbedtls_gcm_crypt_and_tag(&f->gcm,MBEDTLS_GCM_ENCRYPT,length,
            h+16,12,h,32,f->plain,text,16,tag);
    }
    int rc=mbedtls_gcm_auth_decrypt(&f->gcm,length,h+16,12,h,32,tag,16,text,f->plain);
    return rc==MBEDTLS_ERR_GCM_AUTH_FAILED?1:rc;
#elif defined(LP_HOST_TRANSFORMS)
    unsigned char *h=f->wire,*tag=h+32,*text=h+HDR;
    unsigned char *in=enc?f->plain:text,*out=enc?text:f->plain;
    EVP_CIPHER_CTX *ctx=EVP_CIPHER_CTX_new();
    if (!ctx) return -1;
#ifdef LP_FETCHED_GCM
    const EVP_CIPHER *cipher=f->cipher;
#else
    const EVP_CIPHER *cipher=EVP_aes_256_gcm();
#endif
    int n=0,tail=0;
    int ok=(!enc || RAND_bytes(h+16,12)==1) &&
        EVP_CipherInit_ex(ctx,cipher,NULL,f->key,h+16,enc)==1 &&
        EVP_CipherUpdate(ctx,NULL,&n,h,32)==1 &&
        EVP_CipherUpdate(ctx,out,&n,in,length)==1 && n==length &&
        (enc || EVP_CIPHER_CTX_ctrl(ctx,EVP_CTRL_GCM_SET_TAG,16,tag)==1);
    int authenticated=ok && EVP_CipherFinal_ex(ctx,out+n,&tail)==1;
    int authFailure=!enc && ok && !authenticated;
    ok=authenticated && tail==0 &&
        (!enc || EVP_CIPHER_CTX_ctrl(ctx,EVP_CTRL_GCM_GET_TAG,16,tag)==1);
    EVP_CIPHER_CTX_free(ctx);
    if (!ok) wipe(f->plain,sizeof f->plain);
    return ok?0:(authFailure?1:-1);
#elif defined(LP_MBED_SIM) && defined(CONFIG_ARCH_SIM) && defined(CONFIG_HOST_MACOS)
    /* Darwin simulator only. Never fall back to tick-derived entropy. */
    extern int CCRandomGenerateBytes(void *,size_t);
    unsigned char *h=f->wire,*tag=h+32,*text=h+HDR;
    if (enc) {
        if (CCRandomGenerateBytes(h+16,12)) return -1;
        return mbedtls_gcm_crypt_and_tag(&f->gcm,MBEDTLS_GCM_ENCRYPT,length,
            h+16,12,h,32,f->plain,text,16,tag);
    }
    int rc=mbedtls_gcm_auth_decrypt(&f->gcm,length,h+16,12,h,32,tag,16,text,f->plain);
    return rc==MBEDTLS_ERR_GCM_AUTH_FAILED?1:rc;
#elif defined(LP_STM32_LAB)
    return lp_stm32_frame(f->wire,f->plain,f->key,enc,length);
#else
    (void)f;(void)enc;(void)length;
    return -1;
#endif
}
static int prefix_pack(const unsigned char *raw,int n,unsigned char *out) {
    int used=HEAD,prev=0;
    memcpy(out,raw,HEAD);
    for (int i=HEAD;i<n;i+=size(raw+i)) {
        const unsigned char *x=raw+i;
        int common=0;
        if (prev) while (common<255 && common<(int)get16(x) &&
            common<(int)get16(raw+prev) && raw[prev+4+common]==x[4+common]) common++;
        int payload=size(x)-4-common;
        if (used+5+payload>PS) return 0;
        memcpy(out+used,x,4);
        out[used+4]=common;
        memcpy(out+used+5,x+4+common,payload);
        used+=5+payload; prev=i;
    }
    return used;
}
static int prefix_unpack(const unsigned char *in,int len,unsigned char *out,int n) {
    if (len<HEAD || n<HEAD) return -1;
    memcpy(out,in,HEAD);
    int used=HEAD,prev=0;
    for (int i=HEAD;i<len;) {
        if (len-i<5) return -1;
        int same=in[i+4],bytes=size(in+i);
        if (same>(int)get16(in+i) || (same && (!prev || same>(int)get16(out+prev))) ||
            bytes>n-used || bytes+1-same>len-i) return -1;
        memcpy(out+used,in+i,4);
        if (same) memcpy(out+used+4,out+prev+4,same);
        memcpy(out+used+4+same,in+i+5,bytes-4-same);
        prev=used; used+=bytes; i+=bytes+1-same;
    }
    return used==n?0:-1;
}
static unsigned frame_unit(Tree *t) { return (t->wide || fixed(&t->io))?512:256; }
static int sectors(int bytes,unsigned unit) { return (bytes+HDR+unit-1)/unit; }
static unsigned frame_alloc(Tree *t,unsigned count) {
    if (t->wide) return large_alloc(t,count);
    unsigned run=0;
    for (unsigned i=2;i<t->limit;i++) {
        if (t->state[i]) { run=0; continue; }
        if (++run==count) {
            unsigned id=i+1-count;
            memset(t->state+id,3,count);
            t->state[id]|=count<<2;
            return id;
        }
    }
    return 0;
}
/* Adjacent cells often differ in only a counter or key suffix. Keep
 * cell lengths literal. The inverse must validate boundaries before
 * using the preceding cell. No scratch allocation per record. */
static int delta_cells(const unsigned char *src,unsigned char *dst,int n,int inverse) {
    if (src!=dst) memcpy(dst,src,HEAD);
    int prev=0,last=0;
    for (int i=HEAD;i<n;) {
        if (n-i<4) return -1;
        int bytes=size(src+i);
        if (bytes>n-i) return -1;
        if (src!=dst) memcpy(dst+i,src+i,4);
        int shared=bytes<last?bytes:last;
        int j=4;
#if !defined(LP_SCALAR_DELTA) && (defined(__ARM_NEON) || defined(__SSE2__))
        /* Adjacent ranges are disjoint even for the in-place inverse.
         * memcpy allows unaligned cells without aliasing assumptions. */
        /* Two overlapping eight-byte lanes cover short keys. Load
         * both before storing the in-place inverse. */
        if (shared>=12 && shared<20) {
            typedef unsigned char Bytes8 __attribute__((vector_size(8)));
            Bytes8 a,b,c,d;
            const unsigned char *base=(inverse?dst:src)+prev;
            memcpy(&a,src+i+4,8);
            memcpy(&b,base+4,8);
            memcpy(&c,src+i+shared-8,8);
            memcpy(&d,base+shared-8,8);
            a=inverse?a+b:a-b;
            c=inverse?c+d:c-d;
            memcpy(dst+i+4,&a,8);
            memcpy(dst+i+shared-8,&c,8);
            j=shared;
        }
        typedef unsigned char Bytes16 __attribute__((vector_size(16)));
        for (;j+16<=shared;j+=16) {
            Bytes16 a,b;
            memcpy(&a,src+i+j,16);
            memcpy(&b,(inverse?dst:src)+prev+j,16);
            Bytes16 result=inverse?a+b:a-b;
            memcpy(dst+i+j,&result,16);
        }
#elif !defined(LP_SCALAR_DELTA) && defined(__ARM_FEATURE_SIMD32)
        /* Cortex-M DSP extension. Byte lanes wrap independently. */
        for (;j+4<=shared;j+=4) {
            uint8x4_t a,b;
            memcpy(&a,src+i+j,4);
            memcpy(&b,(inverse?dst:src)+prev+j,4);
            uint8x4_t result=inverse?__uadd8(a,b):__usub8(a,b);
            memcpy(dst+i+j,&result,4);
        }
#endif
        for (;j<shared;j++)
            dst[i+j]=inverse?src[i+j]+dst[prev+j]:src[i+j]-src[prev+j];
        if (src!=dst) {
            int start=shared<4?4:shared;
            memcpy(dst+i+start,src+i+start,bytes-start);
        }
        prev=i;
        last=bytes;
        i+=bytes;
    }
    return 0;
}
static int store_frame(Tree *t,unsigned id,const unsigned char *wire,size_t bytes,unsigned unit,int spill) {
    if (storage_write(&t->io,wire,bytes,(size_t)id*unit)) { t->cause="PERSIST.IO"; return -1; }
    t->stats.written+=bytes;
    t->stats.frameWrites++;
    t->stats.frameBytes+=bytes;
    if (spill) {
        t->stats.dirtySpills++;
        t->stats.spillBytes+=bytes;
    }
    return 0;
}
#ifdef LP_INTERNAL_RAM32
#include "spill_buffer.inc"
#endif
static int write_frame(Tree *t,unsigned *location,Page *page,unsigned char *nonce,int spill) {
    unsigned unit=frame_unit(t);
    Frames *f=t->frames;
    int root=*location<2;
    int n=root?28:end(page);
    if (n<HEAD || n>PS) return -1;
    int len=n,compressed=0;
    unsigned char *h=f->wire;
    memset(h,0,BUFFER);
    put32(page->b,sum(t,page->b));
    if (!root && f->method==LZ4_PAGE) {
        int delta=t->wide && sectors(n,unit)>1 && n>=HEAD+3*size(page->b+HEAD);
        /* Dense key-only leaves often fit a single sector as deltas.
         * Try that first on spills. Stop at one sector, otherwise give
         * the other encoding a chance to save at least one more. */
        int deltaFirst=delta && spill && !branch(page) && !get16(page->b+HEAD+2);
        for (int pass=0;pass<=delta && sectors(len,unit)>1;pass++) {
            int useDelta=pass!=deltaFirst;
            if (useDelta && delta_cells(page->b,f->plain,n,0)) return -1;
            const unsigned char *input=useDelta?f->plain:page->b;
            int cap=useDelta?(sectors(len,unit)-1)*unit-HDR:PS;
            unsigned char *output=pass?h:f->scratch;
            int z=LZ4_compress_fast_extState(f->lz,(const char *)input,(char *)output,n,cap,1);
            if (z>0 && sectors(z,unit)<sectors(len,unit)) {
                if (pass) memcpy(f->scratch,h,z);
                len=z; compressed=useDelta?2:1;
            }
        }
    } else if (!root && f->method!=PACK) {
        int trial=0;
        if (f->method==PREFIX) trial=prefix_pack(page->b,n,f->scratch);
#ifdef LP_HOST_TRANSFORMS
        else if (f->method==ZSTD_PAGE) {
            size_t z=ZSTD_compressCCtx(f->zc,f->scratch,PS,page->b,n,1);
            if (!ZSTD_isError(z)) trial=(int)z;
        }
#endif
        if (trial>0 && sectors(trial,unit)<sectors(n,unit)) { len=trial; compressed=1; }
    }
    unsigned count=sectors(len,unit);
    if (!root) {
        *location=frame_alloc(t,count);
        if (!*location) { if (!t->cause) t->cause="PERSIST.CAPACITY"; return -1; }
        if (t->wide) memset(h,0,BUFFER);
    }
    unsigned id=*location;
    memcpy(h,t->wide?"LPD3":unit==512?"LPB2":"LPF1",4);
    put32(h+4,id);
    h[8]=f->method; h[9]=f->sealed; h[10]=compressed;
    put16(h+12,n); put16(h+14,len);
    memcpy(f->plain,compressed?f->scratch:page->b,len);
    if (f->sealed) {
        if (protect(f,1,len)) return -1;
        if (nonce) memcpy(nonce,h+16,12);
    } else memcpy(h+HDR,f->plain,len);
    discard_cached_frame(t,id);
#ifdef LP_INTERNAL_RAM32
    if (spill && f->spills) return spill_buffer_frame(t,f->spills,id,h,count);
#endif
    size_t bytes=count*unit;
    if (store_frame(t,id,h,bytes,unit,spill)) return -1;
#ifdef LP_WRITE_TRACE
    fprintf(stderr,"FRAME,%s,%d,%d,%zu\n",root?"root":branch(page)?"branch":"leaf",n,len,bytes);
#endif
    return 0;
}
static int emit_frame(Tree *t,unsigned *location,Page *page,unsigned char *nonce,int spill) {
    int result=write_frame(t,location,page,nonce,spill);
    if (result && t->sealed) clear_workspace(t);
    return result;
}
static int frame_write(Tree *t,unsigned *location,Page *page,unsigned char *nonce) {
    return emit_frame(t,location,page,nonce,0);
}
static int frame_spill(Tree *t,unsigned *location,Page *page,unsigned char *nonce) {
    return emit_frame(t,location,page,nonce,1);
}
static int frame_read(Tree *t,unsigned id,Page *page) {
    Frames *f=t->frames;
    unsigned char *h=f->wire;
    unsigned unit=frame_unit(t);
    size_t off=(size_t)id*unit;
    unsigned buffered=0;
#ifdef LP_INTERNAL_RAM32
    int slot=spill_find(f->spills,id);
    if (slot>=0) {
        buffered=f->spills->slots[slot].units;
        memcpy(h,f->spills->wire+(size_t)slot*SPILL_UNIT,buffered*SPILL_UNIT);
        t->stats.bufferedReads++;
    }
#endif
    if (!buffered) {
        t->stats.reads++;
        if (storage_read(&t->io,h,unit,off)) { t->cause="PERSIST.IO"; return -1; }
    }
    if (memcmp(h,t->wide?"LPD3":unit==512?"LPB2":"LPF1",4) || get32(h+4)!=id ||
        h[8]!=f->method || h[9]!=f->sealed || h[10]>(t->wide && f->method==LZ4_PAGE?2:1) || h[11]) return -1;
    int n=get16(h+12),len=get16(h+14);
    if (n<HEAD || n>PS || len<1 || len>n || (id<2 && (n!=28 || h[10]))) return -1;
    unsigned count=sectors(len,unit);
    if (id+count>t->limit || (t->wide && id/REGION!=(id+count-1)/REGION)) return -1;
    size_t tail=(count-1)*unit;
    if (buffered && count!=buffered) return -1;
    if (!buffered && tail && storage_read(&t->io,h+unit,tail,off+unit)) { t->cause="PERSIST.IO"; return -1; }
    if (f->sealed) {
        int rc=protect(f,0,len);
        if (rc) {
            if (rc==1) t->cause="PERSIST.AUTH";
            return -1;
        }
    } else memcpy(f->plain,h+HDR,len);
    memset(page,0,sizeof *page);
    memcpy(page->nonce,h+16,12);
    page->units=count;
    if (!h[10]) {
        if (len!=n) return -1;
        memcpy(page->b,f->plain,n);
    } else if (f->method==PREFIX) {
        if (prefix_unpack(f->plain,len,page->b,n)) return -1;
    } else if (f->method==LZ4_PAGE) {
        if (LZ4_decompress_safe((char *)f->plain,(char *)page->b,len,n)!=n) return -1;
#ifdef LP_HOST_TRANSFORMS
    } else if (f->method==ZSTD_PAGE) {
        if (ZSTD_decompressDCtx(f->zd,page->b,n,f->plain,len)!=(size_t)n) return -1;
#endif
    } else return -1;
    if (h[10]==2 && delta_cells(page->b,page->b,n,1)) return -1;
    if (id>=2 && end(page)!=n) return -1;
    return 0;
}
