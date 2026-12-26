/* Only included by an isolated test build. Simulate delayed failures
 * after real cleanup. Fail sync before the call. No production hooks. */
#include <unistd.h>
#include <sys/mman.h>
#include <stdlib.h>
static int failed(int bit) {
    const char *mask=getenv("LP_TEST_CLOSE");
    return mask && (atoi(mask)&bit);
}
static int test_close(int fd) {
    int rc=close(fd);
    return failed(4)?-1:rc;
}
static int test_unmap(void *p,size_t n) {
    int rc=munmap(p,n);
    return failed(2)?-1:rc;
}
static int test_sync(int fd) { return failed(1)?-1:fsync(fd); }
#define close test_close
#define munmap test_unmap
#define fsync test_sync
