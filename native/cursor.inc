/* Positions are valid only during a single read transaction. Store physical
 * IDs and offsets, never pointers that outlive cache replacement. */
static int advance(Tree *t,int slot,int pos,int reverse) {
    const Page *p=&entry(t,slot)->page;
    if (!reverse) return pos+size(p->b+pos);
    if (pos==HEAD) return 0;
    int prev=HEAD;
    /* A reverse walk used to rescan every preceding entry. Build the
     * same sparse offsets as point reads, then back up at most 16 pairs. */
    if (entry(t,slot)->steps<=1) index_offsets(t,slot);
    int lo=0,hi=entry(t,slot)->steps-1;
    while (lo<hi) {
        int mid=(lo+hi)/2;
        if (entry(t,slot)->offsets[mid]<pos) lo=mid+1; else hi=mid;
    }
    if (lo) prev=entry(t,slot)->offsets[lo-1];
    while (prev+size(p->b+prev)<pos) prev+=size(p->b+prev);
    return prev;
}
int tree_next(Tree *t,TreeCursor *c,Item *r,int reverse) {
    if (!t || !r || !c || (unsigned)reverse>1 || c->depth < -1 || c->depth>HEIGHT) return -1;
    if (!c->page[0] && (c->depth!=0 || input_key(t,r))) return -1;
    if (!tree_authorized(t) || t->nd) return -1;
    if (c->page[0] && c->page[0]!=t->root) return -1;
    if (!t->root || c->depth<0) return 0;
    int initial=!c->page[0],descend=initial;
    if (initial) {
        c->page[0]=t->root;
        if (t->wide) memcpy(c->nonce[0],root_nonce(t),12);
    }

    while (c->depth>=0) {
        int d=c->depth,pos;
        if(d>HEIGHT) return -1;
        int slot=borrow(t,c->page[d]);
        if(slot<0) return -1;
        const Page *p=&entry(t,slot)->page;
        if (mismatch(t,p,c->page[d],c->nonce[d])) return -1;
        if (!descend) {
            /* A caller-owned cursor must land on an actual cell boundary.
             * Jump to a known offset, then walk at most 16 cells. */
            int at=c->offset[d],start=HEAD;
            if (at<HEAD || at>=end(p)) return -1;
            if (entry(t,slot)->steps<=1) index_offsets(t,slot);
            int lo=0,hi=entry(t,slot)->steps-1;
            while (lo<hi) {
                int mid=(lo+hi)/2;
                if (entry(t,slot)->offsets[mid]<=at) lo=mid+1; else hi=mid;
            }
            if (lo) start=entry(t,slot)->offsets[lo-1];
            while (start<at) start+=size(p->b+start);
            if (start!=at) return -1;
            pos=advance(t,slot,at,reverse);
        }
        else if (initial && branch(p)) pos=branch_pos(t,slot,r);
        else {
            pos=HEAD;
            if (reverse) {
                pos=0;
                for(int j=HEAD;j<end(p);j+=size(p->b+j)){
                    if(initial && compare(p->b+j,r)>=0) break;
                    pos=j;
                }
            } else if (initial) {
                pos=lower_start(t,slot,r);
                while(pos<end(p) && compare(p->b+pos,r)<0) pos+=size(p->b+pos);
            }
        }
        if(pos<HEAD || pos>=end(p)){
            c->depth--;descend=initial=0;
            continue;
        }
        c->offset[d]=pos;
        const unsigned char *x=p->b+pos;
        if(branch(p)){
            if(d>=HEIGHT) return -1;
            if (t->wide) memcpy(c->nonce[d+1],link_nonce(t,x),12);
            c->page[++c->depth]=child(x);
            descend=1;
            continue;
        }
        r->n=get16(x);r->m=get16(x+2);
        memcpy(r->key,x+4,r->n);memcpy(r->value,x+4+r->n,r->m);
        return 1;
    }
    return 0;
}
