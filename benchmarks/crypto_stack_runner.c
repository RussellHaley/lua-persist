/* Host benchmark only. Use a private colored stack like the NuttX sampler. */
#define main workload_main
#include "workloads/runner.c"
#undef main
#include <pthread.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

typedef struct {
    int argc;
    char **argv;
    int status;
} Work;

static void *run_workload(void *argument) {
    Work *work=argument;
    work->status=workload_main(work->argc,work->argv);
    return NULL;
}

int main(int argc,char **argv) {
    const size_t bytes=256*1024;
    long page=sysconf(_SC_PAGESIZE);
    if (page<=0 || bytes%(size_t)page) return 2;
    size_t mapped=bytes+2*(size_t)page;
    unsigned char *base=mmap(NULL,mapped,PROT_NONE,MAP_PRIVATE|MAP_ANON,-1,0);
    if (base==MAP_FAILED) return 2;
    unsigned char *stack=base+page;
    if (mprotect(stack,bytes,PROT_READ|PROT_WRITE)) {
        munmap(base,mapped);
        return 2;
    }
    memset(stack,0xa5,bytes);
    pthread_attr_t attributes;
    int rc=pthread_attr_init(&attributes);
    if (rc) {
        munmap(base,mapped);
        return 2;
    }
    rc=pthread_attr_setstack(&attributes,stack,bytes);
    Work work={argc,argv,2};
    pthread_t thread;
    if (!rc) rc=pthread_create(&thread,&attributes,run_workload,&work);
    pthread_attr_destroy(&attributes);
    if (rc) {
        fprintf(stderr,"Cannot start benchmark stack: %s\n",strerror(rc));
        munmap(base,mapped);
        return 2;
    }
    if (pthread_join(thread,NULL)) return 2;
    size_t unused=0;
    while (unused<bytes && stack[unused]==0xa5) unused++;
    printf("STACK,%zu,%zu\n",bytes-unused,bytes);
    munmap(base,mapped);
    return work.status;
}
