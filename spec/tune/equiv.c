/* Exercise private codecs in this test translation unit only. */
#include "tree.c"
#include <assert.h>
#include <stdio.h>
static unsigned seed=413;
static unsigned next_random(void) {
    seed=1664525u*seed+1013904223u;
    return seed>>8;
}
int main(void) {
    unsigned char map[PS],raw[PS],delta[PS];
    for (unsigned pass=0;pass<1024;pass++) {
        unsigned first=first_data(pass%REGIONS)%REGION;
        unsigned high=0,best=0,run=0,actual,last;
        for (unsigned i=0;i<PS;i++) {
            if (pass<2) map[i]=pass?255:0;
            else if (pass%3==0) map[i]=(i<pass*3)?255:0;
            else if (pass%3==1) map[i]=next_random();
            else map[i]=next_random()%40?0:255;
        }
        for (unsigned i=first;i<REGION;i++) {
            if ((map[i/8]>>(i%8))&1) {high=i+1; run=0;}
            else if (++run>best) best=run;
        }
        map_summary(map,first,&last,&actual);
        assert(last==high && best==actual);
        memset(raw,0,HEAD);
        int n=HEAD;
        while (n+4<=PS) {
            int k=next_random()%257,v=pass%2?16:next_random()%513;
            if (n+k+v+4>PS) break;
            put16(raw+n,k); put16(raw+n+2,v);
            for (int i=0;i<k+v;i++) raw[n+4+i]=next_random();
            n+=k+v+4;
        }
        assert(!delta_cells(raw,delta,n,0));
        for (int i=HEAD,prev=0;i<n;prev=i,i+=size(raw+i)) {
            for (int j=4;j<size(raw+i);j++) {
                unsigned char want=raw[i+j];
                if (prev && j<size(raw+prev)) want-=raw[prev+j];
                assert(want==delta[i+j]);
            }
        }
        assert(!delta_cells(delta,delta,n,1) && !memcmp(raw,delta,n));
    }
    puts("PASS 1024 map summaries and mixed-width delta encodings with in-place inverse");
}
