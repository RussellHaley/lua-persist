    /* Experiment only: keep most branch pages through one-pass leaf traffic.
     * Reconsider all slots periodically and after two bounded sweeps. */
    Slot *s;
    unsigned last,scanned=0;
    int protect=(t->stats.reads%64)!=0;
    do {
        last=t->hand;
        if (++t->hand==t->pages) t->hand=0;
        s=entry(t,last);
        if (!s->tag) break;
        if (protect && scanned++<2*t->pages && branch(&s->page)) continue;
        if (!s->recent) break;
        s->recent=0;
    } while (1);
