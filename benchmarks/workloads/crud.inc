/* Cross-language schedule shared with bulk.lua. Keep timing boundaries aligned. */
static void windows(void) {
    int keys[1000];
    for(int count=100;count<=1000;count+=900) {
        for(int mode=0;mode<2;mode++) {
            int n=count==100?40:10;
            uint32_t rng=8913;
            for(int r=0;r<n;r++) {
                for(int i=0;i<count;i++) {
                    rng=rng*1664525u+1013904223u;
                    keys[i]=count==100?1+(int)(((uint64_t)rng*nm)>>32):1+i;
                }
                uint64_t a=stamp();
                for(int i=0;i<count;i++) {
                    if(mode && i%250==0) done(READTX);
                    Message m;
                    num(GET,1,keys[i]);read_message(GET,&m,keys[i]);done(GET);
                    if(mode && ((i+1)%250==0 || i+1==count)) done(COMMIT);
                }
                samples[r]=stamp()-a;
            }
            report(count==100?(mode?"many100":"random100"):(mode?"many1000":"seq1000"),n);
        }
    }
}
static void crud(const char *path,int count,int batch,int reps,const char *label) {
    int ids[1000];
    int ops[]={MESSAGE,UPDATE,REMOVE};
    const char *names[]={"create","edit","delete"};
    for(int phase=0;phase<3;phase++) {
        int op=ops[phase];
        for(int r=0;r<reps;r++) {
            for(int j=0;j<count;j++) ids[j]=nm+1+r*count+(count==100?(j*37+17)%100:j);
            uint64_t a=stamp();
            for(int i=0;i<count;i++) {
                if(i%batch==0) done(BEGIN);
                int k=ids[i];
                num(op,1,k);
                if(op==MESSAGE) {num(op,2,k);num(op,3,k%nc);str(op,4,bodies[k%64]);}
                done(op);
                assert(sqlite3_changes(db)==1);
                if((i+1)%batch==0) done(COMMIT);
            }
            samples[r]=stamp()-a;
        }
        char name[48];snprintf(name,sizeof name,"%s%s",names[phase],label);
        report(name,reps);
        disconnect_db();connect_db(path);
        verify(NMSG,nm+(phase==2?0:count*reps));
        for(int k=nm+1;k<=nm+count*reps;k++) {
            num(GET,1,k);
            if(phase!=2) {
                row(GET);
                assert(col(GET,0)==k && col(GET,1)==k && col(GET,2)==k%nc &&
                       !strcmp((const char*)sqlite3_column_text(stmt[GET],3),bodies[k%64]) && col(GET,4)==phase);
            }
            done(GET);
        }
    }
}
