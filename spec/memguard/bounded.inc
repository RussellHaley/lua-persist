/* Shared host study allocator. The session owns the aligned arena. */
#ifndef ARENA_BYTES
#define ARENA_BYTES (512 * 1024)
#endif
enum { ALIGNMENT = _Alignof(max_align_t) };

typedef struct {
    size_t capacity;
    size_t used; /* Zero indicates a free block. */
    size_t previous_span;
    unsigned prior_free, next_free; /* Offsets, ARENA_BYTES denotes the end. */
} Block;

enum { HEADER_BYTES = (sizeof(Block) + ALIGNMENT - 1) / ALIGNMENT * ALIGNMENT };
_Static_assert(ARENA_BYTES % ALIGNMENT == 0, "unaligned arena extent");

typedef struct {
    _Alignas(max_align_t) unsigned char bytes[ARENA_BYTES];
    unsigned first_free;
    size_t live, peak, rejected, longest_scan, attempts;
    size_t fail_from; /* Host-only persistent fault injection, including Lua retries. */
} Arena;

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

static unsigned char *next_block(unsigned char *where, Block block) {
    return where + HEADER_BYTES + block.capacity;
}

static void arena_init(Arena *arena) {
    _Static_assert(ARENA_BYTES <= (unsigned)-1, "arena offset overflow");
    wipe(arena, sizeof *arena);
    set_header(arena->bytes, (Block){.capacity=ARENA_BYTES - HEADER_BYTES,
        .prior_free=ARENA_BYTES, .next_free=ARENA_BYTES});
}

/* Blocks cover the arena in order. The previous span is zero at the start. */
static void link_successor(Arena *arena, unsigned char *at, Block block) {
    unsigned char *next = next_block(at, block);
    if (next == arena->bytes + ARENA_BYTES) return;
    Block following = header(next);
    following.previous_span = (size_t)(next - at);
    set_header(next, following);
}

/* Keep the free list entirely in headers, leaving released payloads zero. */
static void unlink_free(Arena *a, Block b) {
    if (b.prior_free == ARENA_BYTES) a->first_free = b.next_free;
    else {
        Block prev = header(a->bytes + b.prior_free);
        prev.next_free = b.next_free;
        set_header(a->bytes + b.prior_free, prev);
    }
    if (b.next_free != ARENA_BYTES) {
        Block next = header(a->bytes + b.next_free);
        next.prior_free = b.prior_free;
        set_header(a->bytes + b.next_free, next);
    }
}

static void push_free(Arena *a, unsigned char *at, Block b) {
    unsigned offset = (unsigned)(at - a->bytes);
    b.prior_free = ARENA_BYTES;
    b.next_free = a->first_free;
    if (b.next_free != ARENA_BYTES) {
        Block next = header(a->bytes + b.next_free);
        next.prior_free = offset;
        set_header(a->bytes + b.next_free, next);
    }
    a->first_free = offset;
    set_header(at, b);
}

/* The left block is unlisted. The right neighbour, if free, is listed. */
static Block merge_right(Arena *arena, unsigned char *at, Block block) {
    unsigned char *next = next_block(at, block);
    if (next == arena->bytes + ARENA_BYTES) return block;
    Block following = header(next);
    if (following.used) return block;
    unlink_free(arena, following);
    wipe(next, HEADER_BYTES);
    block.capacity += HEADER_BYTES + following.capacity;
    set_header(at, block);
    link_successor(arena, at, block);
    return block;
}

static void resize_block(Arena *arena, unsigned char *at, Block block, size_t size) {
    size_t rounded = (size + ALIGNMENT - 1) / ALIGNMENT * ALIGNMENT;
    size_t unused = block.capacity - rounded;
    if (size < block.used) wipe(at + HEADER_BYTES + size, block.used - size);
    arena->live = arena->live - block.used + size;
    if (arena->peak < arena->live) arena->peak = arena->live;
    block.used = size;
    if (unused >= HEADER_BYTES + ALIGNMENT) {
        block.capacity = rounded;
        unsigned char *next = next_block(at, block);
        Block free_block = {.capacity=unused - HEADER_BYTES,
                            .previous_span=(size_t)(next-at)};
        set_header(next, free_block);
        link_successor(arena, next, free_block);
        push_free(arena, next, merge_right(arena, next, free_block));
    }
    set_header(at, block);
}

static void *take(Arena *arena, size_t size) {
    size_t probes = 0;
    unsigned char *best = NULL;
    Block chosen = {0};
    for (unsigned off = arena->first_free; off != ARENA_BYTES;) {
        unsigned char *at = arena->bytes + off;
        if (++probes > arena->longest_scan) arena->longest_scan = probes;
        Block block = header(at);
        assert(!block.used);
        if (size <= block.capacity && (!best || block.capacity < chosen.capacity)) {
            chosen = block;
            best = at;
            if (block.capacity - size < ALIGNMENT) break;
        }
        off = block.next_free;
    }
    if (!best) return NULL;
    unlink_free(arena, chosen);
    chosen.prior_free = chosen.next_free = 0;
    resize_block(arena, best, chosen, size);
    return best + HEADER_BYTES;
}

static void release(Arena *arena, unsigned char *at, Block block) {
    wipe(at + HEADER_BYTES, block.capacity);
    arena->live -= block.used;
    block.used = 0;
    set_header(at, block);
    if (block.previous_span) {
        unsigned char *previous = at - block.previous_span;
        Block before = header(previous);
        if (!before.used) {
            unlink_free(arena, before);
            wipe(at, HEADER_BYTES);
            before.capacity += HEADER_BYTES + block.capacity;
            at = previous;
            block = before;
            set_header(at, block);
            link_successor(arena, at, block);
        }
    }
    push_free(arena, at, merge_right(arena, at, block));
}

static void *arena_alloc(void *context, void *ptr, size_t old_size, size_t size) {
    Arena *arena = context;
    unsigned char *at = ptr ? (unsigned char *)ptr - HEADER_BYTES : NULL;
    Block block = ptr ? header(at) : (Block){0};
    assert(!ptr || block.used == old_size);
    if (!size) {
        if (ptr) release(arena, at, block);
        return NULL;
    }
    if (size <= block.capacity) {
        resize_block(arena, at, block, size);
        return ptr;
    }
    arena->attempts++;
    void *replacement = (arena->fail_from && arena->attempts >= arena->fail_from)
        ? NULL : take(arena, size);
    if (!replacement) {
        arena->rejected++;
        return NULL;
    }
    if (ptr) {
        memcpy(replacement, ptr, block.used);
        /* take may split the immediately preceding free block. */
        release(arena, at, header(at));
    }
    return replacement;
}
