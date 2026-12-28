#include "sensitive.h"

#include <assert.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>

#include "sensitive_arena.inc"

enum { TEST_BYTES = 16 * 1024, SLOT_COUNT = 96 };

static _Alignas(max_align_t) unsigned char memory[TEST_BYTES];

typedef struct {
    unsigned char *ptr;
    size_t size;
    unsigned char value;
} Slot;

static void check_bytes(const unsigned char *at, size_t count, unsigned char value) {
    for (size_t i = 0; i < count; i++) assert(at[i] == value);
}

static void init(lp_sensitive_session *s) {
    memset(memory, 0xa5, sizeof memory);
    wipe(memory, sizeof memory);
    arena_init(&s->allocator, memory, sizeof memory);
}

static unsigned char *alloc(lp_sensitive_session *s, size_t size) {
    unsigned char *ptr = arena_alloc(s, NULL, 0, size);
    assert(ptr && (uintptr_t)ptr % ALIGNMENT == 0);
    check_bytes(ptr, size, 0);
    return ptr;
}

static void release_slot(lp_sensitive_session *s, Slot *slot) {
    assert(!arena_alloc(s, slot->ptr, slot->size, 0));
    *slot = (Slot){0};
}

static void verify_arena(const Arena *a, const Slot *slots, size_t count) {
    unsigned char listed[TEST_BYTES / ALIGNMENT] = {0};
    unsigned free_blocks = 0;
    uint32_t bin_mask = 0;
    for (unsigned bin = 0; bin < LP_SENSITIVE_FREE_BINS; bin++) {
        if (!(a->free_bins & bin_bit(bin))) continue;
        bin_mask |= bin_bit(bin);
        assert(a->first_free[bin] != a->size);
        unsigned previous = a->size;
        for (unsigned offset = a->first_free[bin]; offset != a->size;) {
            assert(offset < a->size && offset % ALIGNMENT == 0);
            assert(!listed[offset / ALIGNMENT]);
            listed[offset / ALIGNMENT] = 1;
            Block block = header(a->bytes + offset);
            assert(is_free(block) && free_bin(block_capacity(block)) == bin);
            assert(block.used_or_prior_free == previous);
            free_blocks++;
            previous = offset;
            offset = block.next_free;
        }
    }
    assert(a->free_bins == bin_mask && a->free_blocks == free_blocks);

    unsigned previous_span = 0, physical_free = 0, previous_free = 0;
    size_t live = 0, occupied = 0, free_bytes = 0, largest = 0, allocated = 0;
    for (unsigned off = 0; off < a->size;) {
        Block block = header(a->bytes + off);
        unsigned capacity = block_capacity(block);
        const unsigned char *payload = a->bytes + off + HEADER_BYTES;
        assert(capacity >= ALIGNMENT && capacity % ALIGNMENT == 0);
        assert(HEADER_BYTES + capacity <= a->size - off);
        assert(block.previous_span == previous_span);
        assert(listed[off / ALIGNMENT] == !!is_free(block));
        if (is_free(block)) {
            assert(!previous_free);
            check_bytes(payload, capacity, 0);
            free_bytes += capacity;
            if (largest < capacity) largest = capacity;
            physical_free++;
        } else {
            size_t used = block.used_or_prior_free;
            assert(used > 0 && used <= capacity);
            check_bytes(payload + used, capacity - used, 0);
            size_t slot = 0;
            while (slot < count && slots[slot].ptr != payload) slot++;
            assert(slot < count && slots[slot].size == used);
            check_bytes(payload, used, slots[slot].value);
            live += used;
            occupied += HEADER_BYTES + capacity;
            allocated++;
        }
        previous_free = !!is_free(block);
        previous_span = HEADER_BYTES + capacity;
        off += previous_span;
    }

    size_t active_slots = 0;
    for (size_t i = 0; i < count; i++) if (slots[i].ptr) active_slots++;
    assert(allocated == active_slots && free_blocks == physical_free);
    lp_sensitive_usage usage = arena_usage(a);
    assert(usage.reserved == sizeof memory && usage.live == live && usage.peak >= live);
    assert(usage.occupied == occupied && usage.peak_occupied >= occupied);
    assert(arena_available(a) == free_bytes && usage.free_bytes == free_bytes);
    assert(usage.largest_free == largest && (usage.rejected != 0) == (usage.last_rejected != 0));
    assert(usage.live <= usage.occupied && usage.peak <= usage.peak_occupied);
    assert(usage.peak_occupied <= usage.reserved && usage.largest_at_rejection <= usage.free_at_rejection);
}

static void check_growth_and_wipe(void) {
    lp_sensitive_session s = {0};
    init(&s);
    Slot slots[] = {{alloc(&s, 2 * ALIGNMENT + 3), 2 * ALIGNMENT + 3, 0xb1},
                    {alloc(&s, 8 * ALIGNMENT), 8 * ALIGNMENT, 0xd2},
                    {alloc(&s, ALIGNMENT), ALIGNMENT, 0xf3}};
    for (size_t i = 0; i < 3; i++) memset(slots[i].ptr, slots[i].value, slots[i].size);
    release_slot(&s, &slots[1]);

    Slot *first = &slots[0];
    size_t old_size = first->size;
    first->size = 5 * ALIGNMENT + 1;
    assert(arena_alloc(&s, first->ptr, old_size, first->size) == first->ptr);
    check_bytes(first->ptr, old_size, first->value);
    check_bytes(first->ptr + old_size, first->size - old_size, 0);
    memset(first->ptr, first->value, first->size);
    verify_arena(&s.allocator, slots, 3);

    old_size = first->size;
    first->size = 11 * ALIGNMENT + HEADER_BYTES;
    assert(arena_alloc(&s, first->ptr, old_size, first->size) == first->ptr);
    check_bytes(first->ptr, old_size, first->value);
    check_bytes(first->ptr + old_size, first->size - old_size, 0);
    memset(first->ptr, first->value, first->size);
    old_size = first->size;
    first->size--;
    assert(arena_alloc(&s, first->ptr, old_size, first->size) == first->ptr);
    assert(first->ptr[first->size] == 0);
    verify_arena(&s.allocator, slots, 3);

    old_size = first->size;
    first->size = ALIGNMENT + 1;
    assert(arena_alloc(&s, first->ptr, old_size, first->size) == first->ptr);
    verify_arena(&s.allocator, slots, 3);
    old_size = first->size;
    first->size = 1;
    assert(arena_alloc(&s, first->ptr, old_size, first->size) == first->ptr);
    verify_arena(&s.allocator, slots, 3);
    release_slot(&s, &slots[0]);
    release_slot(&s, &slots[2]);
    verify_arena(&s.allocator, slots, 3);
    assert(s.allocator.free_blocks == 1);
}

static void check_move_and_failure(void) {
    lp_sensitive_session s = {0};
    init(&s);
    Slot slots[] = {{alloc(&s, 12 * ALIGNMENT), 12 * ALIGNMENT, 0xe1},
                    {alloc(&s, 3 * ALIGNMENT), 3 * ALIGNMENT, 0xe2},
                    {alloc(&s, ALIGNMENT), ALIGNMENT, 0xe3},
                    {0}};
    for (size_t i = 0; i < 3; i++) memset(slots[i].ptr, slots[i].value, slots[i].size);
    size_t tail = arena_usage(&s.allocator).largest_free;
    slots[3] = (Slot){alloc(&s, tail), tail, 0xe4};
    memset(slots[3].ptr, slots[3].value, slots[3].size);

    unsigned char *hole = slots[0].ptr;
    release_slot(&s, &slots[0]);
    unsigned char *old = slots[1].ptr;
    size_t old_size = slots[1].size;
    slots[1].size = 6 * ALIGNMENT;
    slots[1].ptr = arena_alloc(&s, old, old_size, slots[1].size);
    assert(slots[1].ptr == hole);
    check_bytes(slots[1].ptr, old_size, slots[1].value);
    check_bytes(slots[1].ptr + old_size, slots[1].size - old_size, 0);
    check_bytes(old, old_size, 0);
    memset(slots[1].ptr, slots[1].value, slots[1].size);
    verify_arena(&s.allocator, slots, 4);

    release_slot(&s, &slots[3]);
    lp_sensitive_usage before = arena_usage(&s.allocator);
    assert(before.free_bytes > before.largest_free);
    size_t request = before.largest_free + 1;
    assert(!arena_alloc(&s, NULL, 0, request));
    assert(!arena_alloc(&s, slots[1].ptr, slots[1].size, SIZE_MAX));
    lp_sensitive_usage after = arena_usage(&s.allocator);
    assert(after.rejected == before.rejected + 2);
    assert(after.last_rejected == SIZE_MAX && after.largest_at_rejection == before.largest_free);
    assert(after.free_at_rejection == before.free_bytes);
    assert(after.occupied == before.occupied && after.live == before.live);
    verify_arena(&s.allocator, slots, 4);
    release_slot(&s, &slots[1]);
    release_slot(&s, &slots[2]);
    verify_arena(&s.allocator, slots, 4);
    assert(s.allocator.free_blocks == 1);
}

static void check_segregated_fit(void) {
    lp_sensitive_session s = {0};
    init(&s);
    enum { HOLES = 64 };
    Slot slots[2 * HOLES + 4] = {0};
    for (size_t i = 0; i < 2 * HOLES; i++)
        slots[i] = (Slot){alloc(&s, ALIGNMENT), ALIGNMENT, 0};

    slots[2 * HOLES] = (Slot){alloc(&s, 10 * ALIGNMENT), 10 * ALIGNMENT, 0};
    slots[2 * HOLES + 1] = (Slot){alloc(&s, ALIGNMENT), ALIGNMENT, 0};
    slots[2 * HOLES + 2] = (Slot){alloc(&s, 13 * ALIGNMENT), 13 * ALIGNMENT, 0};
    slots[2 * HOLES + 3] = (Slot){alloc(&s, ALIGNMENT), ALIGNMENT, 0};
    unsigned char *best = slots[2 * HOLES].ptr;
    release_slot(&s, &slots[2 * HOLES]);
    release_slot(&s, &slots[2 * HOLES + 2]);
    for (size_t i = 0; i < 2 * HOLES; i += 2) release_slot(&s, &slots[i]);
    verify_arena(&s.allocator, slots, 2 * HOLES + 4);

    slots[2 * HOLES] = (Slot){alloc(&s, 9 * ALIGNMENT), 9 * ALIGNMENT, 0};
    assert(slots[2 * HOLES].ptr == best);
    assert(arena_usage(&s.allocator).longest_scan == 2);
    verify_arena(&s.allocator, slots, 2 * HOLES + 4);
    for (size_t i = 0; i < 2 * HOLES + 4; i++) release_slot(&s, &slots[i]);
    verify_arena(&s.allocator, slots, 2 * HOLES + 4);
}

static uint32_t random_word(uint32_t *state) {
    *state = *state * UINT32_C(1664525) + UINT32_C(1013904223);
    return *state >> 8;
}

static void check_random_realloc(uint32_t seed) {
    lp_sensitive_session s = {0};
    Slot slots[SLOT_COUNT] = {0};
    init(&s);
    for (unsigned i = 0; i < 5000; i++) {
        Slot *slot = &slots[random_word(&seed) % SLOT_COUNT];
        unsigned operation = random_word(&seed) % 8;
        size_t size = 0;
        if (operation != 0) {
            size = 1 + random_word(&seed) % (operation < 5 ? 192 : 1536);
            if (operation == 7 && i % 31 == 0) size = SIZE_MAX;
        }
        lp_sensitive_usage before = arena_usage(&s.allocator);
        unsigned char *ptr = arena_alloc(&s, slot->ptr, slot->size, size);
        if (ptr) {
            size_t retained = size < slot->size ? size : slot->size;
            assert((uintptr_t)ptr % ALIGNMENT == 0);
            check_bytes(ptr, retained, slot->value);
            check_bytes(ptr + retained, size - retained, 0);
            *slot = (Slot){ptr, size, (unsigned char)(1 + random_word(&seed) % 255)};
            memset(ptr, slot->value, slot->size);
        } else if (size == 0) {
            *slot = (Slot){0};
        } else {
            lp_sensitive_usage after = arena_usage(&s.allocator);
            assert(after.rejected == before.rejected + 1 && after.last_rejected == size);
            assert(after.occupied == before.occupied && after.live == before.live);
            assert(after.free_at_rejection == before.free_bytes);
            assert(after.largest_at_rejection == before.largest_free);
        }
        verify_arena(&s.allocator, slots, SLOT_COUNT);
    }
    for (size_t i = 0; i < SLOT_COUNT; i++) release_slot(&s, &slots[i]);
    verify_arena(&s.allocator, slots, SLOT_COUNT);
    assert(s.allocator.free_blocks == 1);
    assert(arena_available(&s.allocator) == sizeof memory - HEADER_BYTES);
}

int main(void) {
    assert(HEADER_BYTES <= 16);
    check_growth_and_wipe();
    check_move_and_failure();
    check_segregated_fit();
    for (uint32_t seed = 1; seed <= 4; seed++) check_random_realloc(seed);
    puts("Sensitive arena checks passed");
    return 0;
}
