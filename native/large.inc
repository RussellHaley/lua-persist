/* LPS3. Directory and map pages use three physical slots. Two are
 * reachable from durable roots. Always stage in the remaining slot.
 * Metadata uses the same AEAD provider, with a distinct header domain. */
enum { SECTOR=512, META_UNITS=9, DIR_BASE=2, MAP_BASE=29, MAP_AREA=27 };
static unsigned map_base(unsigned r) { return r*REGION+(r?0:MAP_BASE); }
static unsigned first_data(unsigned r) { return map_base(r)+MAP_AREA; }
static unsigned char *directory(Tree *t,unsigned seq) { return t->large.dir[seq%3]; }
static unsigned char *descriptor(unsigned char *dir,unsigned r) { return dir+64+r*20; }
static unsigned char *current_dir(Tree *t) { return directory(t,t->seq); }
static unsigned char *prior_dir(Tree *t) { return directory(t,t->seq?t->seq-1:0); }
static int corrupt(Tree *t) { t->cause="PERSIST.INTEGRITY"; return -1; }
static int meta_io(Tree *t,unsigned pos,unsigned char *buf,unsigned n,int write,unsigned char *nonce) {
    Frames *f=t->frames;
    unsigned char *h=f->wire;
    size_t bytes=SECTOR,off=(size_t)pos*SECTOR;
    unsigned len=n;
    if (write) {
        /* Preserve slot addresses and full-size fallback. The authenticated
         * length distinguishes shorter LZ4 payloads from original pages. */
        if (n==PS && f->method==LZ4_PAGE) {
            int z=LZ4_compress_fast_extState(f->lz,(const char *)buf,(char *)f->plain,n,PS-HDR,1);
            if (z>0) len=(unsigned)z;
        }
        bytes=sectors(len,SECTOR)*SECTOR;
        memset(h,0,bytes);
        memcpy(h,"LPS3",4);
        put32(h+4,pos);
        put32(h+8,len);
        put32(h+12,f->method);
        if (len==n) memcpy(f->plain,buf,n);
        if (protect(f,1,(int)len)) return -1;
        if (nonce) memcpy(nonce,h+16,12);
        if (storage_write(&t->io,h,bytes,off)) { t->cause="PERSIST.IO"; return -1; }
        t->stats.written+=bytes;
        t->stats.metadataWrites++;
        t->stats.metadataBytes+=bytes;
    } else {
        t->stats.reads++;
        t->stats.metadataReads++;
        if (storage_read(&t->io,h,bytes,off)) { t->cause="PERSIST.IO"; return -1; }
        len=get32(h+8);
        if (memcmp(h,"LPS3",4) || get32(h+4)!=pos || !len ||
            len>n || (len!=n && (n!=PS || f->method!=LZ4_PAGE)) ||
            get32(h+12)!=f->method) return corrupt(t);
        size_t tail=(sectors(len,SECTOR)-1)*SECTOR;
        if (tail && storage_read(&t->io,h+SECTOR,tail,off+SECTOR)) { t->cause="PERSIST.IO"; return -1; }
        int rc=protect(f,0,(int)len);
        if (rc || (nonce && memcmp(nonce,h+16,12))) {
            if (rc>=0) t->cause="PERSIST.AUTH";
            return -1;
        }
        if (len==n) memcpy(buf,f->plain,n);
        else if (LZ4_decompress_safe((char *)f->plain,(char *)buf,len,n)!=(int)n) return corrupt(t);
    }
    return 0;
}
static int read_map(Tree *t,unsigned r,unsigned char *d,unsigned char *map) {
    if (!d[0]) { memset(map,0,PS); return 0; }
    if (d[0]>3) return corrupt(t);
    return meta_io(t,map_base(r)+(d[0]-1)*META_UNITS,map,PS,0,d+8);
}
static int used(const unsigned char *m,unsigned i) { return (m[i/8]>>(i%8))&1; }
static unsigned region_end(Tree *t,unsigned r) {
    unsigned end=(r+1)*REGION;
    return end>t->limit?t->limit:end;
}
/* Build the union of both published maps plus allocations in flight. */
static int load_union(Tree *t,unsigned r) {
    Large *v=&t->large;
    unsigned char *a=descriptor(current_dir(t),r),*b=descriptor(prior_dir(t),r);
    if (read_map(t,r,a,v->map)) return -1;
    if (b[0] && b[0]!=a[0]) {
        if (read_map(t,r,b,v->other)) return -1;
        for (unsigned i=0;i<PS;i++) v->map[i]|=v->other[i];
    }
    if (t->spillCount) {
        unsigned char *d=descriptor(directory(t,t->seq+1),r);
        if (d[0] && d[0]!=a[0]) {
            if (read_map(t,r,d,v->other)) return -1;
            for (unsigned i=0;i<PS;i++) v->map[i]|=v->other[i];
        }
    }
    for (unsigned j=0;j<v->count;j++) {
        unsigned id=v->extents[j]>>4;
        if (id/REGION!=r) continue;
        for (unsigned i=id%REGION;i<id%REGION+(v->extents[j]&15);i++)
            v->map[i/8]|=1u<<(i%8);
    }
    v->loaded=r+1;
    return 0;
}
/* Return a sector address, zero for no fit, or -1 for a map error. */
static int find_extent(Tree *t,unsigned n) {
    Large *v=&t->large;
    unsigned regions=(t->limit+REGION-1)/REGION;
    for (unsigned j=0;j<regions;j++) {
        unsigned r=(v->start+j)%regions;
        unsigned char *d=descriptor(current_dir(t),r);
        if (d[0] && get16(d+4)<n) continue;
        if (v->loaded!=r+1 && load_union(t,r)) return -1;
        unsigned run=0;
        for (unsigned id=first_data(r);id<region_end(t,r);id++) {
            unsigned i=id%REGION;
            if (i%8==0 && v->map[i/8]==255) { id+=7; run=0; continue; }
            if (used(v->map,i)) { run=0; continue; }
            if (++run<n) continue;
            unsigned first=id+1-n;
            for (unsigned k=i+1-n;k<=i;k++) v->map[k/8]|=1u<<(k%8);
            v->extents[v->count++]=(first<<4)|n;
            v->start=r;
            return first;
        }
    }
    return 0;
}
static int toggle(Tree *t,unsigned extent,int add) {
    Large *v=&t->large;
    unsigned id=extent>>4,n=extent&15,r=id/REGION;
    if (!n || n>META_UNITS || id>=t->limit || id<first_data(r) || id+n>region_end(t,r))
        return corrupt(t);
    for (unsigned i=id%REGION;i<id%REGION+n;i++) {
        if (used(v->map,i)==add) return corrupt(t);
        v->map[i/8]^=1u<<(i%8);
    }
    return 0;
}
/* Summarize the complete region, including any space above a temporary
 * file cap. Only skip uniform aligned words. Mixed words retain bit order. */
static void map_summary(const unsigned char *map,unsigned first,unsigned *high,unsigned *best) {
    unsigned run=0,last=0,longest=0;
    for (unsigned i=first;i<REGION;i++) {
        if (!(i%32)) {
            uint32_t word;
            memcpy(&word,map+i/8,sizeof word);
            if (!word) {
                run+=32;
                if (run>longest) longest=run;
                i+=31;
                continue;
            }
            if (word==UINT32_MAX) {
                last=i+32;
                run=0;
                i+=31;
                continue;
            }
        }
        if (used(map,i)) { last=i+1; run=0; }
        else if (++run>longest) longest=run;
    }
    *high=last;
    *best=longest;
}
static int record_removed_extent(Tree *t,unsigned extent) {
    Large *v=&t->large;
    /* A transaction-local frame can be retired before its allocation
     * reaches a staged map. Its sectors were free in both durable maps. */
    if (t->spillCount) {
        for (unsigned i=v->count;i>0;i--) {
            if (v->extents[i-1]!=extent) continue;
            if (v->loaded==(extent>>4)/REGION+1 && toggle(t,extent,0)) return -1;
            v->extents[i-1]=v->extents[--v->count];
            t->stats.spillRewrites++;
            return 0;
        }
    }
    if (v->count+v->removedCount>=LARGE_EXTENTS) return corrupt(t);
    v->removedCount++;
    v->extents[LARGE_EXTENTS-v->removedCount]=extent;
    return 0;
}
static int stage_maps(Tree *t,unsigned char *next,int final) {
    Large *v=&t->large;
    unsigned char changed[REGIONS]={0};
    unsigned live=get32(next+20),retired=0,previous=get32(next+24);
    if (final) for (unsigned i=0;i<t->nd;i++) {
        Dirty *d=t->dirty[i];
        if (d->old && record_removed_extent(t,(d->old<<4)|d->p.units)) return -1;
    }
    if (final) for (unsigned i=0;i<t->nr;i++)
        if (record_removed_extent(t,t->retired[i])) return -1;
    for (unsigned i=0;i<v->count;i++) {
        changed[(v->extents[i]>>4)/REGION]=1;
        live+=v->extents[i]&15;
    }
    for (unsigned i=0;i<v->removedCount;i++) {
        changed[(v->extents[LARGE_EXTENTS-1-i]>>4)/REGION]=1;
        retired+=v->extents[LARGE_EXTENTS-1-i]&15;
    }
    if (retired>live) return corrupt(t);
    put32(next+20,live-retired);

    for (unsigned r=0;r<REGIONS;r++) if (changed[r]) {
        unsigned char *d=descriptor(next,r),*old=descriptor(prior_dir(t),r);
        if (read_map(t,r,d,v->map)) return -1;
        for (unsigned i=0;i<v->count;i++)
            if ((v->extents[i]>>4)/REGION==r && toggle(t,v->extents[i],1)) return -1;
        unsigned char *committed=descriptor(current_dir(t),r);
        if (t->spillCount && read_map(t,r,committed,v->other)) return -1;
        for (unsigned i=0;i<v->removedCount;i++) {
            unsigned entry=v->extents[LARGE_EXTENTS-1-i],start=entry>>4;
            if (start/REGION!=r) continue;
            if (toggle(t,entry,0)) return -1;
            /* Replaced unpublished pages were never in the old root. */
            if (!t->spillCount || used(v->other,start%REGION)) previous+=entry&15;
            else t->stats.spillRewrites++;
        }
        unsigned slot=1;
        while (slot==committed[0] || slot==old[0]) slot++;
        unsigned high,best;
        map_summary(v->map,first_data(r)%REGION,&high,&best);
        memset(d,0,20);
        if (high) {
            d[0]=slot;
            put16(d+2,high);
            put16(d+4,best);
            if (meta_io(t,map_base(r)+(slot-1)*META_UNITS,v->map,PS,1,d+8)) return -1;
        }
    }
    put32(next+24,previous);
    v->loaded=v->count=v->removedCount=0;
    return 0;
}
static unsigned large_alloc(Tree *t,unsigned n) {
    Large *v=&t->large;
    if (v->count+v->removedCount>=LARGE_EXTENTS || !n || n>META_UNITS) return 0;
    int id=find_extent(t,n);
    if (!id && t->spillCount && v->removedCount) {
        /* Materialize pending retirements before reporting capacity. Only
         * transaction-local extents can become immediately reusable. */
        if (stage_maps(t,directory(t,t->seq+1),0)) return 0;
        id=find_extent(t,n);
    }
    if (!id) t->cause="PERSIST.CAPACITY";
    return id>0?(unsigned)id:0;
}
/* Reuse the third directory slot and its authenticated map slots while
 * staging. Neither published generation may be overwritten. */
static int prepare_large_spill(Tree *t,int final) {
    Large *v=&t->large;
    unsigned char *next=directory(t,t->seq+1);
    if (!t->spillCount) {
        memcpy(next,current_dir(t),PS);
        put32(next+24,0);
        v->loaded=v->count=v->removedCount=0;
    } else if (final) {
        /* If both sets fit, stage the spill and publication edits together.
         * The buffer also has to hold any dirty frames allocated bottom-up
         * and every old extent retired during final publication. */
        unsigned extents=v->count+v->removedCount+t->nr;
        for (unsigned i=0;i<t->nd;i++)
            extents+=(t->dirty[i]->id!=0)+(t->dirty[i]->old!=0);
        if (extents>LARGE_EXTENTS && stage_maps(t,next,0)) return -1;
    } else if (v->count+v->removedCount>LARGE_EXTENTS-2) {
        if (stage_maps(t,next,0)) return -1;
    }
    return 0;
}
static unsigned large_end(Tree *t) {
    unsigned end=t->seq?MAP_BASE:2;
    for (unsigned r=0;r<REGIONS;r++) {
        unsigned a=get16(descriptor(current_dir(t),r)+2);
        unsigned b=get16(descriptor(prior_dir(t),r)+2);
        if (a || b) end=r*REGION+(a>b?a:b);
    }
    return end;
}
static int large_open(Tree *t,int create,size_t bytes,const char *path) {
    unsigned char marker[2][32]={{0}};
    if (create) {
        for (unsigned i=0;i<2;i++) if (meta_io(t,i,marker[i],32,1,NULL)) return -1;
        if (barrier(t) || (!fixed(&t->io) && storage_created(path))) return -1;
        return 0;
    }
    if (bytes>t->limit*(size_t)SECTOR) return corrupt(t);
    for (unsigned i=0;i<2;i++) {
        if (meta_io(t,i,marker[i],32,0,NULL)) return -1;
        unsigned seq=get32(marker[i]);
        if (seq && (seq&1)!=i) return corrupt(t);
        if (seq>t->seq) t->seq=seq;
    }
    unsigned previous=get32(marker[1-(t->seq&1)]);
    if (t->seq && previous!=t->seq-1) return corrupt(t);
    for (unsigned i=0;i<2;i++) {
        unsigned seq=get32(marker[i]);
        if (!seq) continue;
        unsigned char *dir=directory(t,seq);
        if (meta_io(t,DIR_BASE+(seq%3)*META_UNITS,dir,PS,0,marker[i]+4)) return -1;
        if (get32(dir)!=seq || get32(dir+4)>=t->limit || get32(dir+4)<first_data(0))
            return corrupt(t);
    }
    if ((size_t)large_end(t)*SECTOR>bytes) return corrupt(t);
    t->root=t->work=get32(current_dir(t)+4);
    if (t->root) {
        Page p;
        if (read_page(t,t->root,&p)) return -1;
        if (memcmp(p.nonce,current_dir(t)+8,12)) return corrupt(t);
    }
    return 0;
}
static int large_space(Tree *t,Space *s) {
    unsigned units=s->fileBytes/SECTOR,reserved=units<MAP_BASE?units:MAP_BASE;
    for (unsigned r=0;r<REGIONS;r++) {
        unsigned base=map_base(r);
        if (units>base) reserved+=units-base<MAP_AREA?units-base:MAP_AREA;
    }
    s->metadataBytes=reserved*SECTOR;
    s->liveBytes=get32(current_dir(t)+20)*SECTOR;
    s->previousBytes=get32(current_dir(t)+24)*SECTOR;
    uint64_t total=(uint64_t)s->metadataBytes+s->liveBytes+s->previousBytes;
    if (total>s->fileBytes) return corrupt(t);
    s->reusableBytes=units*SECTOR-(unsigned)total;
    unsigned end=large_end(t)*SECTOR;
    if (end>s->fileBytes) return corrupt(t);
    s->tailBytes=s->fileBytes-end;
    return 0;
}
