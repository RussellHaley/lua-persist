/* Aligned boundary tags and segregated free lists. List links live in headers
 * so all reusable payload remains zero. */
enum { ALIGNMENT = _Alignof(max_align_t), BLOCK_FREE = 1, EXACT_BINS = 8 };

typedef struct {
    unsigned capacity_flags;
    unsigned previous_span; /* Zero for the first block. */
    unsigned used_or_prior_free;
    unsigned next_free;
} Block;

enum { HEADER_BYTES = (sizeof(Block) + ALIGNMENT - 1) / ALIGNMENT * ALIGNMENT };

_Static_assert(ALIGNMENT >= 2 && ALIGNMENT % 2 == 0, "free flag needs an alignment bit");

typedef lp_sensitive_arena Arena;

static void wipe(void *ptr, size_t size) {
    volatile unsigned char *bytes = ptr;
    while (size--) *bytes++ = 0;
}

static Block header(const unsigned char *where) {
    Block block;
    memcpy(&block, where, sizeof block);
    return block;
}

static void set_header(unsigned char *where, Block block) {
    memcpy(where, &block, sizeof block);
}

static unsigned block_capacity(Block block) {
    return block.capacity_flags & ~(unsigned)BLOCK_FREE;
}

static int is_free(Block block) {
    return block.capacity_flags & BLOCK_FREE;
}

static unsigned free_bin(unsigned capacity) {
    unsigned units = capacity / ALIGNMENT;
    if (units <= EXACT_BINS) return units - 1;
    unsigned bin = EXACT_BINS - 3 + (unsigned)(sizeof(unsigned) * CHAR_BIT - 1 -
        __builtin_clz(units));
    return bin < LP_SENSITIVE_FREE_BINS ? bin : LP_SENSITIVE_FREE_BINS - 1;
}

static uint32_t bin_bit(unsigned bin) {
    return UINT32_C(1) << bin;
}

static unsigned first_bin(uint32_t mask) {
    return (unsigned)__builtin_ctzl(mask);
}

static unsigned last_bin(uint32_t mask) {
    return (unsigned)(sizeof(unsigned long) * CHAR_BIT - 1 - __builtin_clzl(mask));
}

static void link_successor(Arena *arena, unsigned char *at, unsigned capacity) {
    unsigned span = HEADER_BYTES + capacity;
    unsigned char *next = at + span;
    if (next == arena->bytes + arena->size) return;
    Block block = header(next);
    block.previous_span = span;
    set_header(next, block);
}

static void unlink_free(Arena *a, Block block) {
    unsigned capacity = block_capacity(block);
    unsigned prior = block.used_or_prior_free, next = block.next_free;
    if (prior == a->size) {
        unsigned bin = free_bin(capacity);
        a->first_free[bin] = next;
        if (next == a->size) a->free_bins &= ~bin_bit(bin);
    } else {
        Block previous = header(a->bytes + prior);
        previous.next_free = next;
        set_header(a->bytes + prior, previous);
    }
    if (next != a->size) {
        Block following = header(a->bytes + next);
        following.used_or_prior_free = prior;
        set_header(a->bytes + next, following);
    }
    a->free_bytes -= capacity;
    a->free_blocks--;
}

static void push_free(Arena *a, unsigned char *at, unsigned capacity, unsigned previous_span) {
    unsigned offset = (unsigned)((uintptr_t)at - (uintptr_t)a->bytes);
    unsigned bin = free_bin(capacity);
    uint32_t bit = bin_bit(bin);
    unsigned first = a->free_bins & bit ? a->first_free[bin] : a->size;
    if (first != a->size) {
        Block following = header(a->bytes + first);
        following.used_or_prior_free = offset;
        set_header(a->bytes + first, following);
    }
    a->first_free[bin] = offset;
    a->free_bins |= bit;
    a->free_bytes += capacity;
    a->free_blocks++;
    set_header(at, (Block){capacity | BLOCK_FREE, previous_span, a->size, first});
}

static void arena_init(Arena *a, unsigned char *bytes, unsigned size) {
    *a = (Arena){.bytes=bytes, .size=size};
    push_free(a, bytes, size - HEADER_BYTES, 0);
}

static size_t arena_available(const Arena *a) {
    return a->free_bytes;
}

static size_t arena_occupied(const Arena *a) {
    return a->size - arena_available(a) - (size_t)a->free_blocks * HEADER_BYTES;
}

static size_t largest_free(const Arena *a) {
    if (!a->free_bins) return 0;
    unsigned bin = last_bin(a->free_bins);
    unsigned largest = 0;
    for (unsigned off = a->first_free[bin]; off != a->size;) {
        Block block = header(a->bytes + off);
        unsigned capacity = block_capacity(block);
        if (capacity > largest) largest = capacity;
        if (bin < EXACT_BINS) break;
        off = block.next_free;
    }
    return largest;
}

static lp_sensitive_usage arena_usage(const Arena *a) {
    return (lp_sensitive_usage){
        .reserved=a->size, .live=a->live, .peak=a->peak, .rejected=a->rejected,
        .longest_scan=a->longest_scan, .occupied=arena_occupied(a),
        .peak_occupied=a->peak_occupied, .free_bytes=arena_available(a),
        .largest_free=largest_free(a), .last_rejected=a->last_rejected,
        .free_at_rejection=a->free_at_rejection, .largest_at_rejection=a->largest_at_rejection,
        .gc_steps=a->gc_steps, .full_collections=a->full_collections
    };
}

/* Swallow the free block's header before any of its bytes become payload. */
static unsigned absorb_right(Arena *a, unsigned char *next, Block following) {
    unlink_free(a, following);
    wipe(next, HEADER_BYTES);
    return HEADER_BYTES + block_capacity(following);
}

static unsigned merge_right(Arena *a, unsigned char *at, unsigned capacity) {
    unsigned char *next = at + HEADER_BYTES + capacity;
    if (next == a->bytes + a->size) return capacity;
    Block following = header(next);
    if (is_free(following)) capacity += absorb_right(a, next, following);
    return capacity;
}

/* Capacity can include a previously absorbed right neighbour. */
static void resize_block(Arena *a, unsigned char *at, Block block, unsigned capacity,
    unsigned size, unsigned rounded) {
    unsigned old_size = is_free(block) ? 0 : block.used_or_prior_free;
    if (size < old_size) wipe(at + HEADER_BYTES + size, old_size - size);

    unsigned unused = capacity - rounded;
    if (unused >= HEADER_BYTES + ALIGNMENT) {
        capacity = rounded;
        unsigned span = HEADER_BYTES + capacity;
        unsigned char *after = at + span;
        unsigned remainder = unused - HEADER_BYTES;
        if (size < old_size) remainder = merge_right(a, after, remainder);
        link_successor(a, after, remainder);
        push_free(a, after, remainder, span);
    } else if (capacity != block_capacity(block)) {
        link_successor(a, at, capacity);
    }
    set_header(at, (Block){capacity, block.previous_span, size, 0});
    a->live = a->live - old_size + size;
    if (a->peak < a->live) a->peak = a->live;
    size_t occupied = arena_occupied(a);
    if (a->peak_occupied < occupied) a->peak_occupied = occupied;
}

static void *take(Arena *a, unsigned size, unsigned rounded) {
    if (rounded > arena_available(a)) return NULL;

    /* The first bin with a fit contains a smallest suitable block. */
    uint32_t candidates = a->free_bins & ~(bin_bit(free_bin(rounded)) - UINT32_C(1));
    unsigned best = a->size, capacity = 0;
    Block chosen = {0};
    size_t probes = 0;
    while (candidates && best == a->size) {
        unsigned bin = first_bin(candidates);
        for (unsigned off = a->first_free[bin]; off != a->size;) {
            Block block = header(a->bytes + off);
            unsigned available = block_capacity(block);
            probes++;
            if (available >= rounded && (best == a->size || available < capacity)) {
                best = off;
                capacity = available;
                chosen = block;
                if (available == rounded || bin < EXACT_BINS) break;
            }
            off = block.next_free;
        }
        candidates &= ~bin_bit(bin);
    }
    if (a->longest_scan < probes) a->longest_scan = probes;
    if (best == a->size) return NULL;

    unsigned char *at = a->bytes + best;
    unlink_free(a, chosen);
    resize_block(a, at, chosen, capacity, size, rounded);
    return at + HEADER_BYTES;
}

static void release(Arena *a, unsigned char *at, Block block) {
    unsigned capacity = block_capacity(block);
    wipe(at + HEADER_BYTES, capacity);
    a->live -= block.used_or_prior_free;

    if (block.previous_span) {
        unsigned char *previous = at - block.previous_span;
        Block before = header(previous);
        if (is_free(before)) {
            unlink_free(a, before);
            wipe(at, HEADER_BYTES);
            capacity += block.previous_span;
            at = previous;
            block = before;
        }
    }
    capacity = merge_right(a, at, capacity);
    link_successor(a, at, capacity);
    push_free(a, at, capacity, block.previous_span);
}

static void *arena_alloc(void *context, void *ptr, size_t old_size, size_t size) {
    lp_sensitive_session *session = context;
    Arena *a = &session->allocator;
    unsigned char *at = ptr ? (unsigned char *)ptr - HEADER_BYTES : NULL;
    Block block = ptr ? header(at) : (Block){0};
    assert(!ptr || (!is_free(block) && block.used_or_prior_free == old_size));
    (void)old_size;
    if (!size) {
        if (ptr) release(a, at, block);
        return NULL;
    }

    /* The aligned arena bound also leaves enough room for rounding. */
    if (size <= a->size - HEADER_BYTES) {
        unsigned rounded = (unsigned)((size + ALIGNMENT - 1) / ALIGNMENT * ALIGNMENT);
        if (ptr) {
            unsigned capacity = block_capacity(block);
            if (rounded > capacity) {
                unsigned char *next = at + HEADER_BYTES + capacity;
                if (next != a->bytes + a->size) {
                    Block following = header(next);
                    if (is_free(following) && rounded <= capacity + HEADER_BYTES +
                            block_capacity(following))
                        capacity += absorb_right(a, next, following);
                }
            }
            if (rounded <= capacity) {
                resize_block(a, at, block, capacity, (unsigned)size, rounded);
                return ptr;
            }
        }

        void *replacement = take(a, (unsigned)size, rounded);
        if (replacement) {
            if (ptr) {
                memcpy(replacement, ptr, block.used_or_prior_free);
                /* Taking the replacement may change the old block's predecessor. */
                release(a, at, header(at));
            }
            return replacement;
        }
    }

    a->rejected++;
    a->last_rejected = size;
    a->free_at_rejection = arena_available(a);
    a->largest_at_rejection = largest_free(a);
    return NULL;
}
