#include <time.h>
#include <sys/resource.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <assert.h>
static uint64_t stamp(void) {
    struct timespec t;
    assert(!clock_gettime(CLOCK_MONOTONIC_RAW,&t));
    return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;
}
static uint64_t samples[50000];
static int cmp_time(const void *a,const void *b) {
    uint64_t x=*(const uint64_t *)a,y=*(const uint64_t *)b;
    return (x>y)-(x<y);
}
static void report(const char *op,int n) {
    assert(n>0 && n<=50000);
    uint64_t sum=0;
    for(int i=0;i<n;i++) sum+=samples[i];
    qsort(samples,n,sizeof *samples,cmp_time);
    printf("TIME,%s,%d,%llu,%llu,%llu,%llu,%llu\n",op,n,(unsigned long long)sum,
        (unsigned long long)samples[(n-1)/2],(unsigned long long)samples[(n*95-1)/100],
        (unsigned long long)samples[(n*99-1)/100],(unsigned long long)samples[n-1]);
}
static void memory(size_t lua_peak,size_t sql_peak,size_t pages) {
    struct rusage r;
    assert(!getrusage(RUSAGE_SELF,&r));
    size_t rss=r.ru_maxrss;
#ifndef __APPLE__
    rss*=1024;
#endif
    printf("MEM,%zu,%zu,%zu,%zu\n",rss,lua_peak,sql_peak,pages);
}
