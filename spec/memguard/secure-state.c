/* Host-only feasibility probe for a separate, bounded, wiping Lua state. */
#define _POSIX_C_SOURCE 200809L
#ifdef __APPLE__
#define _DARWIN_C_SOURCE
#endif
#ifdef __NuttX__
#error "secure-state is a host experiment"
#endif
#include <assert.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/resource.h>
#include <lua.h>
#include <lauxlib.h>

enum { ARENA_BYTES = 512 * 1024, ALIGNMENT = _Alignof(max_align_t) };

typedef struct {
    size_t capacity;
    size_t used; /* Zero indicates a free block. */
    size_t previous_span;
} Block;

enum { HEADER_BYTES = (sizeof(Block) + ALIGNMENT - 1) / ALIGNMENT * ALIGNMENT };
_Static_assert(ARENA_BYTES % ALIGNMENT == 0, "unaligned arena extent");

typedef struct {
    _Alignas(max_align_t) unsigned char bytes[ARENA_BYTES];
    size_t live, peak, rejected;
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
    wipe(arena, sizeof *arena);
    set_header(arena->bytes, (Block){.capacity=ARENA_BYTES - HEADER_BYTES});
}

/* Blocks cover the arena in order. The previous span is zero at the start. */
static void link_successor(Arena *arena, unsigned char *at, Block block) {
    unsigned char *next = next_block(at, block);
    if (next == arena->bytes + ARENA_BYTES) return;
    Block following = header(next);
    following.previous_span = (size_t)(next - at);
    set_header(next, following);
}

static Block merge_right(Arena *arena, unsigned char *at, Block block) {
    unsigned char *next = next_block(at, block);
    if (next == arena->bytes + ARENA_BYTES) return block;
    Block following = header(next);
    if (following.used) return block;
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
        (void)merge_right(arena, next, free_block);
    }
    set_header(at, block);
}

static void *take(Arena *arena, size_t size) {
    unsigned char *end = arena->bytes + ARENA_BYTES;
    for (unsigned char *at = arena->bytes; at < end;) {
        Block block = header(at);
        if (!block.used && size <= block.capacity) {
            resize_block(arena, at, block, size);
            return at + HEADER_BYTES;
        }
        at = next_block(at, block);
    }
    return NULL;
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
            at = previous;
            block = merge_right(arena, previous, before);
        }
    }
    (void)merge_right(arena, at, block);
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
    void *replacement = take(arena, size);
    if (!replacement) {
        arena->rejected++;
        return NULL;
    }
    if (ptr) {
        memcpy(replacement, ptr, block.used);
        release(arena, at, block);
    }
    return replacement;
}

static void assert_zero(const unsigned char *ptr, size_t size) {
    for (size_t i = 0; i < size; i++) assert(ptr[i] == 0);
}

static void assert_valid(Arena *arena) {
    size_t total_live = 0, previous_span = 0;
    unsigned char *end = arena->bytes + ARENA_BYTES;
    for (unsigned char *at = arena->bytes; at < end;) {
        assert((size_t)(at - arena->bytes) % ALIGNMENT == 0);
        assert((size_t)(end - at) >= HEADER_BYTES);
        Block block = header(at);
        assert(block.previous_span == previous_span);
        assert(block.capacity % ALIGNMENT == 0 && block.capacity >= ALIGNMENT);
        assert(block.capacity <= (size_t)(end - at) - HEADER_BYTES);
        assert(block.used <= block.capacity);
        total_live += block.used;
        if (!block.used) assert_zero(at + HEADER_BYTES, block.capacity);
        previous_span = HEADER_BYTES + block.capacity;
        at += previous_span;
    }
    assert(total_live == arena->live);
}

static void probe_allocator(Arena *arena) {
    arena_init(arena);
    unsigned char *old = arena_alloc(arena, NULL, 0, 128);
    assert(old);
    memset(old, 0x5a, 128);
    assert(!arena_alloc(arena, old, 128, ARENA_BYTES));
    for (size_t i = 0; i < 128; i++) assert(old[i] == 0x5a);
    size_t shrink = 128 - ALIGNMENT;
    assert(shrink > 0);
    assert(arena_alloc(arena, old, 128, shrink) == old);
    assert_zero(old + shrink, 128 - shrink);
    assert(!arena_alloc(arena, old, shrink, 0));
    assert(!arena->live);
    assert_zero(arena->bytes + HEADER_BYTES, ARENA_BYTES - HEADER_BYTES);
    assert(header(arena->bytes).capacity == ARENA_BYTES - HEADER_BYTES);

    void *first = arena_alloc(arena, NULL, 0, 512);
    void *middle = arena_alloc(arena, NULL, 0, 512);
    void *last = arena_alloc(arena, NULL, 0, 512);
    assert(first && middle && last);
    memset(middle, 0x5a, 512);
    assert(!arena_alloc(arena, first, 512, 0));
    assert(!arena_alloc(arena, last, 512, 0));
    assert_valid(arena);
    assert(arena_alloc(arena, middle, 512, 32) == middle);
    assert_valid(arena);
    assert(!arena_alloc(arena, middle, 32, 0));
    assert_valid(arena);

    old = arena_alloc(arena, NULL, 0, 64);
    assert(old);
    memset(old, 0x5a, 64);
    unsigned char *grown = arena_alloc(arena, old, 64, 1024);
    assert(grown && grown != old);
    for (size_t i = 0; i < 64; i++) assert(grown[i] == 0x5a);
    assert_zero(old, 64);
    assert(!arena_alloc(arena, grown, 1024, 0));
    assert_zero(arena->bytes + HEADER_BYTES, ARENA_BYTES - HEADER_BYTES);
}

static void execute(lua_State *state, const char *code) {
    int result = luaL_loadstring(state, code);
    if (result == LUA_OK) result = lua_pcall(state, 0, 0, 0);
    if (result != LUA_OK) {
        fprintf(stderr, "Lua probe failed: %s\n", lua_tostring(state, -1));
        exit(1);
    }
}

static double milliseconds(void) {
    struct timespec now;
    assert(clock_gettime(CLOCK_MONOTONIC, &now) == 0);
    return now.tv_sec * 1000.0 + now.tv_nsec / 1000000.0;
}

static const char *workload =
    "local sum = 0; for j = 1, 12 do local rows = {}; "
    "for i = 1, 120 do rows[i] = {i, 'example-' .. i} end; "
    "sum = sum + rows[120][1] end; checks = sum";

static lua_State *new_state(lua_Alloc allocate, void *context) {
#if LUA_VERSION_NUM >= 505
    return lua_newstate(allocate, context, 1234567);
#else
    return lua_newstate(allocate, context);
#endif
}

typedef struct { size_t live, peak; } HeapMeter;
static void *heap_alloc(void *context, void *ptr, size_t old_size, size_t size) {
    HeapMeter *heap = context;
    size_t old = ptr ? old_size : 0;
    if (!size) {
        free(ptr);
        heap->live -= old;
        return NULL;
    }
    void *result = realloc(ptr, size);
    if (result) {
        heap->live = heap->live - old + size;
        if (heap->live > heap->peak) heap->peak = heap->live;
    }
    return result;
}

static void profile(const char *arm, Arena *arena) {
    int bounded = strcmp(arm, "bounded") == 0;
    HeapMeter heap = {0};
    double before = milliseconds();
    if (bounded) arena_init(arena);
    lua_State *state = bounded ? new_state(arena_alloc, arena) : new_state(heap_alloc, &heap);
    assert(state);
    double opened = milliseconds();
    execute(state, workload);
    double finished = milliseconds();
    assert(lua_getglobal(state, "checks") == LUA_TNUMBER);
    assert(lua_tointeger(state, -1) == 1440);
    lua_pop(state, 1);
    size_t peak = bounded ? arena->peak : heap.peak;
    lua_close(state);
    if (bounded) {
        assert(!arena->live);
        wipe(arena, sizeof *arena);
    } else {
        assert(!heap.live);
    }
    double closed = milliseconds();
    struct rusage usage;
    assert(!getrusage(RUSAGE_SELF, &usage));
    size_t rss = usage.ru_maxrss;
#ifndef __APPLE__
    rss *= 1024;
#endif
    printf("%s,%.6f,%.6f,%.6f,%zu,%zu,%zu\n", arm, opened-before, finished-opened,
           closed-finished, peak, bounded ? (size_t)ARENA_BYTES : 0, rss);
}

int main(int argc, char **argv) {
    static Arena arena;
    if (argc == 2 && (!strcmp(argv[1], "ordinary") || !strcmp(argv[1], "bounded"))) {
        profile(argv[1], &arena);
        return 0;
    }
    assert(argc == 1);
    probe_allocator(&arena);
    arena_init(&arena);
    double start = milliseconds();
    lua_State *bounded = new_state(arena_alloc, &arena);
    assert(bounded);
    double open_ms = milliseconds() - start;
    lua_State *ordinary = luaL_newstate();
    assert(ordinary);
    execute(bounded, "private_record = 'synthetic private value'");
    assert(lua_getglobal(ordinary, "private_record") == LUA_TNIL);
    lua_pop(ordinary, 1);

    start = milliseconds();
    execute(ordinary, workload);
    double ordinary_ms = milliseconds() - start;
    start = milliseconds();
    execute(bounded, workload);
    double bounded_ms = milliseconds() - start;
    assert(lua_getglobal(bounded, "checks") == LUA_TNUMBER);
    assert(lua_tointeger(bounded, -1) == 1440);
    lua_pop(bounded, 1);
    assert_valid(&arena);
    size_t workload_peak = arena.peak;

    assert(luaL_loadstring(bounded, "local a = {}; for i = 1, 2000000 do a[i] = i end") == LUA_OK);
    assert(lua_pcall(bounded, 0, 0, 0) == LUA_ERRMEM);
    assert(arena.rejected > 0);
    lua_pop(bounded, 1);
    execute(bounded, "status = 17");
    assert_valid(&arena);

    lua_close(ordinary);
    start = milliseconds();
    lua_close(bounded);
    assert(!arena.live);
    assert(header(arena.bytes).capacity == ARENA_BYTES - HEADER_BYTES);
    assert_zero(arena.bytes + HEADER_BYTES, ARENA_BYTES - HEADER_BYTES);
    size_t pressure_peak = arena.peak;
    size_t rejected = arena.rejected;
    wipe(&arena, sizeof arena);
    assert_zero((const unsigned char *)&arena, sizeof arena);
    double close_ms = milliseconds() - start;
    printf("PASS secure state arena %d workload_peak %zu pressure_peak %zu rejected %zu\n",
           ARENA_BYTES, workload_peak, pressure_peak, rejected);
    printf("Host sample ms open %.3f ordinary %.3f bounded %.3f close_and_verify %.3f\n",
           open_ms, ordinary_ms, bounded_ms, close_ms);
    return 0;
}
