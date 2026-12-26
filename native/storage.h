#ifndef LP_STORAGE_H
#define LP_STORAGE_H
#include <stdint.h>
/* A dedicated range, relative to a board-owned controller. All callbacks
 * are synchronous and return zero only on complete success. The context
 * must outlive the tree. ready checks the original media generation. */
typedef struct {
    void *context;
    uint32_t first, count, sectorBytes;
    int (*ready)(void *);
    int (*read)(void *,uint32_t first,uint32_t count,void *dst);
    int (*write)(void *,uint32_t first,uint32_t count,const void *src);
    int (*flush)(void *);
    /* Non-null only for NOR with independently erasable 4096-byte units.
     * write must program an erased unit, handling smaller program pages. */
    int (*erase)(void *,uint32_t sector);
} LPDevice;
struct lua_State;
/* Trusted platform code issues a capability for an already provisioned range. */
void lp_push_device(struct lua_State *,const LPDevice *);
#endif
