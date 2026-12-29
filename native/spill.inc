/* Classic file staging uses state 3 for unpublished pages, and state 7 for
 * protected old pages superseded by this transaction. No per-spill metadata
 * is needed. The old root remains valid until the publication barrier. */
static Dirty *touch_dirty(Tree *t,unsigned i) {
    Dirty *d=t->dirty[i];
    memmove(t->dirty+i,t->dirty+i+1,(t->nd-i-1)*sizeof *t->dirty);
    t->dirty[t->nd-1]=d;
    return d;
}
#ifdef LP_FRAMES
enum { SPILL_REUSED=1u<<15, SPILL_AGE=SPILL_REUSED-1 };
static void touch_framed(Tree *t,unsigned slot,int reused) {
    if (t->dirtyClock==SPILL_AGE) {
        /* Keep recency ordered across wrap, with ties among adjacent ages. */
        for (unsigned i=0;i<t->nd;i++) {
            unsigned stamp=t->dirtyAge[i];
            t->dirtyAge[i]=(stamp&SPILL_REUSED)|((stamp&SPILL_AGE)>>1);
        }
        t->dirtyClock>>=1;
    }
    t->dirtyAge[slot]=++t->dirtyClock|(reused?SPILL_REUSED:0);
}
static int prepare_large_spill(Tree *,int);
static int record_removed_extent(Tree *,unsigned);
/* Evict leaves first. A branch is eligible only after every child has
 * a physical address. Its parent stays resident and receives the nonce. */
static unsigned char *virtual_link(Tree *t,unsigned id) {
    for (unsigned i=0;i<t->nd;i++) {
        Dirty *d=t->dirty[i];
        if (!d->id || !branch(&d->p)) continue;
        for (int j=HEAD;j<end(&d->p);j+=size(d->p.b+j)) {
            unsigned char *ptr=d->p.b+j+4+get16(d->p.b+j);
            if (get32(ptr)==id) return ptr;
        }
    }
    return NULL;
}
static int spill_frame_leaf(Tree *t) {
    /* A second edit gives the leaf a finite advantage over a single
     * traversal. Count approximately two budget-sized passes, including
     * the ancestor touches in each pass. */
    unsigned i=t->nd, oldest=UINT32_MAX;
    unsigned reuseBonus=2*t->dirtyLimit*(t->spillDepth+1);
    for (unsigned j=0;j<t->nd;j++) {
        Dirty *d=t->dirty[j];
        if (!d->id) { i=j; break; }
        if (d->id==t->work || branch(&d->p)) continue;
        unsigned stamp=t->dirtyAge[j];
        unsigned priority=(stamp&SPILL_AGE)+((stamp&SPILL_REUSED)?reuseBonus:0);
        if (priority<oldest) { i=j; oldest=priority; }
    }
    if (i==t->nd) {
        for (i=0;i<t->nd;i++) {
            Dirty *b=t->dirty[i];
            if (b->id==t->work) continue;
            int j=HEAD;
            while (j<end(&b->p) && get32(b->p.b+j+4+get16(b->p.b+j))<VIRTUAL)
                j+=size(b->p.b+j);
            if (j==end(&b->p)) break;
        }
        if (i==t->nd) return 0;
    }
    Dirty *d=t->dirty[i];
    unsigned last=t->nd-1, lastid=VIRTUAL+last;
    unsigned char *link=d->id?virtual_link(t,d->id):NULL;
    unsigned char *move=t->dirty[last]->id && i!=last?virtual_link(t,lastid):NULL;
    if ((d->id && !link) || (i!=last && t->dirty[last]->id &&
        !move && t->work!=lastid)) return -1;
    if (t->wide) {
        if (prepare_large_spill(t,0)) return -1;
        t->spillCount=1;
        if (d->old && record_removed_extent(t,(d->old<<4)|d->p.units)) return -1;
    }
    if (d->id) {
        unsigned loc=VIRTUAL;
        if (frame_spill(t,&loc,&d->p,t->wide?link+4:NULL)) return -1;
        put32(link,loc);
        if (!t->wide) t->spillCount++;
    }
    if (!t->wide && d->old) {
        unsigned count=t->state[d->old]>>2;
        for (unsigned j=d->old;j<d->old+count;j++) t->state[j]|=128;
    }
    if (i!=last) {
        t->dirty[i]=t->dirty[last];
        t->dirtyAge[i]=t->dirtyAge[last];
        if (t->dirty[i]->id) t->dirty[i]->id=VIRTUAL+i;
        if (move) put32(move,VIRTUAL+i);
        if (t->work==lastid) t->work=VIRTUAL+i;
    }
    t->nd--;
    dirty_put(t,d);
    return 1;
}
#endif
/* Called only between complete edits, when no recursive edit holds a Dirty
 * pointer. Recently edited ancestors and leaves stay resident. */
static int spill_pages(Tree *t,int remove) {
    if (!t->dirtyLimit) return 0;
    unsigned spare=HEIGHT+2;
#ifdef LP_FRAMES
    if (t->frames && t->nd) {
        /* An edit can copy each level missing from staging. A non-delete
         * can also split once at each level and allocate a new root. The
         * resident root never spills. */
        unsigned levels=t->spillDepth+1;
        spare=levels-(t->work>=VIRTUAL);
        if (!remove) spare+=levels+1;
        if (spare>t->dirtyLimit) spare=t->dirtyLimit;
    }
#else
    (void)remove;
#endif
    unsigned target=t->dirtyLimit-spare;
    while (t->nd>target) {
#ifdef LP_FRAMES
        if (t->frames) {
            int rc=spill_frame_leaf(t);
            if (rc<0) return -1;
            if (!rc) break;
            continue;
        }
#endif
        Dirty *d=t->dirty[0];
        if (d->id) {
            if (write_page(t,d->id,&d->p)) return -1;
            t->spillCount++;
            t->stats.dirtySpills++;
            t->stats.spillBytes+=PS;
        }
        memmove(t->dirty,t->dirty+1,(--t->nd)*sizeof *t->dirty);
        dirty_put(t,d);
    }
    return 0;
}
static int spill_supported(Tree *t) {
    if (!t || fixed(&t->io) || t->legacy || (t->sealed && !t->wide)) return 0;
#ifdef LP_FRAMES
    if (!t->wide && t->frames && t->frames->method==PACK) return 0;
#endif
#ifdef LP_INTERNAL_RAM32
    if (!t->wide) return 0;
#endif
    return 1;
}
int tree_dirty_limit(Tree *t,unsigned pages) {
    if (!spill_supported(t) || t->begun || t->nd || t->spillCount ||
        (pages && (pages<16 || pages>MAXDIRTY))) return -1;
#ifdef LP_INTERNAL_RAM32
    if (pages && !t->frames->spills) {
        t->frames->spills=tree_alloc(t,LP_TRANSFORM,sizeof(SpillBuffer));
        if (!t->frames->spills) return -1;
    } else if (!pages && t->frames->spills) {
        tree_free(t,LP_TRANSFORM,t->frames->spills,sizeof(SpillBuffer));
        t->frames->spills=NULL;
    }
#endif
    t->dirtyLimit=pages;
    return 0;
}
