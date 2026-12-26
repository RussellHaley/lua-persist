/* Only committed pages use this path. Borrow a slot until the very next
 * page read. Sparse offsets are rebuilt lazily after slot replacement. */
static int borrow(Tree *t,unsigned id) {
    if(id<2 || id>=t->limit) return -1;
    int slot=cached(t,id);
    if (slot>=0) return slot;
    Page tmp;
    return load_slot(t,id,&tmp,1);
}
static void index_offsets(Tree *t,int slot) {
    const Page *p=&entry(t,slot)->page;
    unsigned n=0;
    entry(t,slot)->steps=1;
    for(int i=HEAD;i<end(p);i+=size(p->b+i))
        if(n++%16==0) entry(t,slot)->offsets[entry(t,slot)->steps++-1]=i;
}
static int lower_start(Tree *t,int slot,const Item *r) {
    const Page *p=&entry(t,slot)->page;
    uint16_t *offset=entry(t,slot)->offsets;
    /* First access to a leaf is generally a cold point lookup. */
    if(!entry(t,slot)->steps){
        entry(t,slot)->steps=1;
        return HEAD;
    }
    if(entry(t,slot)->steps==1) index_offsets(t,slot);
    int a=0,b=entry(t,slot)->steps-1;
    while(a<b){
        int mid=(a+b)/2;
        if(compare(p->b+offset[mid],r)<=0) a=mid+1;
        else b=mid;
    }
    return a?offset[a-1]:HEAD;
}
static int branch_pos(Tree *t,int slot,const Item *r) {
    const Page *p=&entry(t,slot)->page;
    int pos=lower_start(t,slot,r);
    for(int j=pos+size(p->b+pos);j<end(p);j+=size(p->b+j)){
        if(compare(p->b+j,r)>0) break;
        pos=j;
    }
    return pos;
}
static int point(Tree *t,Item *r) {
    unsigned id=t->root;
    unsigned char nonce[12];
    if (t->wide) memcpy(nonce,root_nonce(t),12);
    for(int depth=0;depth<=HEIGHT;depth++){
        int slot=borrow(t,id);
        if(slot<0) return -1;
        const Page *p=&entry(t,slot)->page;
        if (mismatch(t,p,id,nonce)) return -1;
        if(branch(p)){
            const unsigned char *x=p->b+branch_pos(t,slot,r);
            if (t->wide) memcpy(nonce,link_nonce(t,x),12);
            id=child(x);
            continue;
        }
        for(int j=lower_start(t,slot,r);j<end(p);j+=size(p->b+j)){
            const unsigned char *x=p->b+j;
            int d=compare(x,r);
            if(d>0) break;
            if(!d){
                r->m=get16(x+2);
                memcpy(r->value,x+4+r->n,r->m);
                return 1;
            }
        }
        return 0;
    }
    return -1;
}
