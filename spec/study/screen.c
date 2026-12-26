#include <stdio.h>
#include <stdint.h>
#include <assert.h>
#include <time.h>
#include <string.h>
#include <lzf.h>
#include <lz4.h>
#include <fastlz.h>
#include <heatshrink_encoder.h>
#include <heatshrink_decoder.h>
static heatshrink_encoder e;
static heatshrink_decoder d;
static lzf_state_t ht;
static LZ4_stream_t state;
static uint64_t now(void){
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC,&t);
    return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;
}
static int heat(int enc,uint8_t *src,int n,uint8_t *out) {
    if(enc) heatshrink_encoder_reset(&e); else heatshrink_decoder_reset(&d);
    int pos=0,used=0;
    for(int step=0;step<10000;step++){
        size_t a=0,b=0;
        if(pos<n){
            int rc=enc?(int)heatshrink_encoder_sink(&e,src+pos,n-pos,&a):
                       (int)heatshrink_decoder_sink(&d,src+pos,n-pos,&a);
            assert(rc>=0);
            pos+=a;
        } else {
            int rc=enc?(int)heatshrink_encoder_finish(&e):(int)heatshrink_decoder_finish(&d);
            assert(rc>=0);
            if(!rc) return used;
        }
        assert(used<8192);
        int rc=enc?(int)heatshrink_encoder_poll(&e,out+used,8192-used,&b):
                   (int)heatshrink_decoder_poll(&d,out+used,8192-used,&b);
        assert(rc>=0);
        used+=b;
    }
    return -1;
}
int main(void){
    static uint8_t inbuf[4112],tmp[8208],result[8192];
    uint8_t *src=inbuf+8,*dst=tmp+8;
    for(int mode=0;mode<4;mode++){
        rewind(stdin);
        int n,pages=0,raw=0,total=0,packed=0;
        uint64_t a=0,b=0;
        while(fread(&n,4,1,stdin)){
            assert(n>=16 && n<=4096 && fread(src,1,n,stdin)==(size_t)n);
            int z=0,r=0;
            uint64_t t=now();
            if(mode==0) z=LZ4_compress_fast_extState(&state,(char*)src,(char*)dst,n,8192,1);
            if(mode==1) z=fastlz_compress_level(1,src,n,dst);
            if(mode==2) z=heat(1,src,n,dst);
            if(mode==3){
                struct lzf_header_s *h=NULL;
                memset(ht,0,sizeof ht);
                z=lzf_compress(src,n,dst,8192,ht,&h);
                assert(z>0 && h);
                z=h->lzf_type?z-7:0;
            }
            uint64_t mid=now();
            assert(z>0 || (mode==3 && !z));
            if(mode==0) r=LZ4_decompress_safe((char*)dst,(char*)result,z,n);
            if(mode==1) r=fastlz_decompress(dst,z,result,n);
            if(mode==2) r=heat(0,dst,z,result);
            if(mode==3 && z) r=lzf_decompress(dst,z,result,n);
            b+=now()-mid;
            a+=mid-t;
            if(z) assert(r==n && !memcmp(src,result,n));
            if(!z || z>n) z=n;
            pages++; raw+=n; total+=z; packed+=((z+48+255)/256)*256;
        }
        assert(pages);
        printf("%s,%d,%d,%d,%d,%llu,%llu,%zu\n",((char*[]){"lz4","fastlz","heatshrink","lzf"})[mode],
            pages,raw,total,packed,(unsigned long long)a,(unsigned long long)b,
            ((size_t[]){sizeof state,0,sizeof e+sizeof d,sizeof ht})[mode]);
    }
}
