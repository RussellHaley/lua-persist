#ifndef LP_SENSITIVE_H
#define LP_SENSITIVE_H

#include <stddef.h>
#include <stdint.h>

typedef struct lua_State lua_State;

enum { LP_SENSITIVE_VALUE_BYTES = 256, LP_SENSITIVE_MIN_ARENA = 4096 };

typedef enum {
    LP_SENSITIVE_INCREMENTAL = 1,
    LP_SENSITIVE_GENERATIONAL
} lp_sensitive_gc;

typedef enum {
    LP_SENSITIVE_OK = 0,
    LP_SENSITIVE_DENIED,
    LP_SENSITIVE_BUSY,
    LP_SENSITIVE_INVALID,
    LP_SENSITIVE_FAILED
} lp_sensitive_code;

typedef enum {
    LP_SENSITIVE_NIL = 0,
    LP_SENSITIVE_BOOLEAN,
    LP_SENSITIVE_INTEGER,
    LP_SENSITIVE_BYTES
} lp_sensitive_kind;

typedef struct {
    lp_sensitive_kind kind;
    union {
        int boolean;
        int64_t integer;
        struct {
            size_t length;
            unsigned char bytes[LP_SENSITIVE_VALUE_BYTES];
        } text;
    } value;
} lp_sensitive_value;

typedef enum {
    LP_SENSITIVE_NONE = 0,
    LP_SENSITIVE_ABORTED,
    LP_SENSITIVE_COMMITTED,
    LP_SENSITIVE_UNKNOWN
} lp_sensitive_certainty;

typedef struct {
    lp_sensitive_certainty certainty;
    int reconcile;
} lp_sensitive_outcome;

typedef struct {
    int state_closed, owner_closed, checked, flags, reconcile;
} lp_sensitive_retirement;

typedef struct {
    size_t reserved, live, peak, rejected, longest_scan;
    /* Occupied spans include each live block's header and alignment padding. */
    size_t occupied, peak_occupied;
    /* Free space describes reusable payload and excludes free block headers. */
    size_t free_bytes, largest_free;
    size_t last_rejected, free_at_rejection, largest_at_rejection;
    size_t gc_steps, full_collections;
} lp_sensitive_usage;

typedef enum {
    LP_SENSITIVE_OPEN,
    LP_SENSITIVE_ADMIT,
    LP_SENSITIVE_DELIVER
} lp_sensitive_phase;

/* Return 1 to allow, 0 to deny a grant, or -1 for authority revocation.
 * The candidate is only supplied for delivery, once its scalar shape and
 * size have been checked. The trusted authorizer can restrict it further. */
typedef int (*lp_sensitive_authorize)(void *context, lp_sensitive_phase phase,
    int64_t grant, uint32_t operation, const lp_sensitive_value *argument,
    const lp_sensitive_value *candidate);
/* Called inside the restricted child with context as its only argument.
 * Return a real Sensitive SDK policy owner and a trusted operation function.
 * The operation function receives (request, operation, argument) and returns
 * one bounded scalar. Only load reviewed host-supplied code. */
typedef int (*lp_sensitive_bootstrap)(lua_State *L);

typedef struct {
    lp_sensitive_gc gc;
    unsigned lua_seed; /* Supply fresh host entropy for Lua 5.5 and later. */
    int64_t opening_grant;
    void *context;
    lp_sensitive_authorize authorize;
    lp_sensitive_bootstrap bootstrap;
} lp_sensitive_options;

/* Internal allocator bookkeeping. Block headers are stored as bytes inside
 * the aligned buffer, so the caller may supply an aligned byte array. */
enum { LP_SENSITIVE_FREE_BINS = 24 };
typedef struct {
    unsigned char *bytes;
    unsigned size, first_free[LP_SENSITIVE_FREE_BINS];
    uint32_t free_bins;
    unsigned free_bytes, free_blocks;
    size_t live, peak, peak_occupied, rejected, longest_scan;
    size_t last_rejected, free_at_rejection, largest_at_rejection;
    size_t gc_steps, full_collections;
} lp_sensitive_arena;

/* Zero-initialize the descriptor. Only the serialized owner thread may call
 * this API. The descriptor and context must outlive the arena reservation.
 * Keep the descriptor, context and exchanged values outside the arena.
 * Arena storage is exclusively borrowed until state_closed. Use a fresh
 * descriptor for the next session after checking retirement and completing
 * any reconciliation. The caller verifies physical placement and controls
 * external result lifetimes. */
typedef struct {
    lua_State *state;
    void *memory;
    size_t memory_bytes;
    lp_sensitive_options options;
    lp_sensitive_arena allocator;
    lp_sensitive_usage usage;
    lp_sensitive_retirement retirement;
    lp_sensitive_code retirement_code;
    int ready, running, retiring, terminal;
} lp_sensitive_session;

size_t lp_sensitive_alignment(void);
const char *lp_sensitive_gc_mode(lua_State *L);
lp_sensitive_code lp_sensitive_open(lp_sensitive_session *s, void *arena, size_t bytes,
    const lp_sensitive_options *options);
/* Operation zero is reserved for startup authorization. On failure, result
 * is cleared. The optional outcome describes failure certainty, including
 * any need to check durable state before retrying an operation. */
lp_sensitive_code lp_sensitive_request(lp_sensitive_session *s, int64_t grant, uint32_t operation,
    const lp_sensitive_value *argument, lp_sensitive_value *result, lp_sensitive_outcome *outcome);
lp_sensitive_code lp_sensitive_retire(lp_sensitive_session *s, lp_sensitive_retirement *status);
lp_sensitive_usage lp_sensitive_get_usage(const lp_sensitive_session *s);

#endif
