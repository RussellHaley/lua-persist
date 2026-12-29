/* RAM32 can defer sealed spill frames in the unused portion of its fixed
 * pool. Frames already have their physical addresses and authenticated
 * nonces. Only transaction-local references can name a buffered frame. */
enum { SPILL_UNIT=512, SPILL_SECTORS=112, SPILL_BUCKETS=128, SPILL_TAIL=1 };
typedef struct {
    unsigned id;
    unsigned char units,previous,next,hashNext; /* list links are slot + 1 */
} BufferedSpill;
struct SpillBuffer {
    BufferedSpill slots[SPILL_SECTORS];
    unsigned char first,last;
    unsigned char buckets[SPILL_BUCKETS];
    unsigned char wire[SPILL_SECTORS*SPILL_UNIT];
};

static int spill_find(const SpillBuffer *b,unsigned id) {
    if (!b) return -1;
    for (unsigned link=b->buckets[id%SPILL_BUCKETS];link;link=b->slots[link-1].hashNext)
        if (b->slots[link-1].id==id) return (int)link-1;
    return -1;
}
static void spill_remove(SpillBuffer *b,unsigned slot) {
    BufferedSpill *s=&b->slots[slot];
    if (s->previous) b->slots[s->previous-1].next=s->next;
    else b->first=s->next;
    if (s->next) b->slots[s->next-1].previous=s->previous;
    else b->last=s->previous;
    unsigned char *link=&b->buckets[s->id%SPILL_BUCKETS];
    while (*link!=slot+1) link=&b->slots[*link-1].hashNext;
    *link=s->hashNext;
    wipe(b->wire+slot*SPILL_UNIT,s->units*SPILL_UNIT);
    memset(s,0,s->units*sizeof *s);
}
static int spill_flush_one(Tree *t,SpillBuffer *b) {
    unsigned slot=b->first-1;
    BufferedSpill *s=&b->slots[slot];
    if (store_frame(t,s->id,b->wire+slot*SPILL_UNIT,s->units*SPILL_UNIT,SPILL_UNIT,1)) return -1;
    discard_cached_frame(t,s->id);
    spill_remove(b,slot);
    return 0;
}
static int spill_buffer_frame(Tree *t,SpillBuffer *b,unsigned id,const unsigned char *wire,unsigned units) {
    for (;;) {
        unsigned run=0;
        for (unsigned i=0;i<SPILL_SECTORS;i++) {
            if (b->slots[i].id) { run=0; continue; }
            if (++run!=units) continue;
            unsigned slot=i+1-units;
            BufferedSpill *s=&b->slots[slot];
            unsigned char *bucket=&b->buckets[id%SPILL_BUCKETS];
            *s=(BufferedSpill){.id=id,.units=units,.previous=b->last,.hashNext=*bucket};
            *bucket=slot+1;
            for (unsigned j=slot+1;j<=i;j++) b->slots[j].id=SPILL_TAIL;
            if (b->last) b->slots[b->last-1].next=slot+1;
            else b->first=slot+1;
            b->last=slot+1;
            memcpy(b->wire+slot*SPILL_UNIT,wire,units*SPILL_UNIT);
            t->stats.bufferedSpills++;
            return 0;
        }
        if (spill_flush_one(t,b)) return -1;
    }
}

static void spill_discard(Tree *t,unsigned id) {
    if (id>=VIRTUAL) return;
    SpillBuffer *b=t->frames->spills;
    int slot=spill_find(b,id);
    if (slot>=0) {
        discard_cached_frame(t,id);
        spill_remove(b,(unsigned)slot);
        t->stats.elidedSpills++;
    }
}
static void spill_clear(Tree *t) {
    SpillBuffer *b=t->frames?t->frames->spills:NULL;
    if (!b) return;
    while (b->first) {
        unsigned slot=b->first-1;
        discard_cached_frame(t,b->slots[slot].id);
        spill_remove(b,slot);
    }
}
static int spill_flush(Tree *t) {
    SpillBuffer *b=t->frames->spills;
    while (b && b->first) if (spill_flush_one(t,b)) return -1;
    return 0;
}
