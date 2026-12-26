#define main original_main
#include "../seven/raw.c"
#undef main
int main(int argc,char **argv) {
    assert(argc==3);
    nc=1000; nm=10000;
    FILE *f=fopen(argv[2],"rb"); assert(f);
    for(int i=0;i<64;i++) assert(fread(bodies[i],1,96,f)==96);
    fclose(f);
    connect_db(argv[1]);
    for(int i=1;i<=40;i++) seed(CONTACT,i);
    for(int i=1;i<=400;i++) seed(MESSAGE,i);
    disconnect_db(); connect_db(argv[1]);
    timed("get1",GET,500); timed("phone1",PHONE,300);
    int sizes[]={20,100,128,129,500,1000,5000,10000};
    for(int op=LATEST;op<=PEERS;op+=PEERS-LATEST) {
        check(sqlite3_finalize(stmt[op]));
        const char *s=op==LATEST?"SELECT id,stamp,peer,body,flag FROM messages ORDER BY stamp DESC,id DESC LIMIT ?":
            "SELECT peer FROM messages ORDER BY stamp DESC,id DESC LIMIT ?";
        check(sqlite3_prepare_v2(db,s,-1,&stmt[op],NULL));
    }
    for(int k=0;k<8;k++){
        int n=sizes[k],reps=2000/n;
        if(reps<2)reps=2;
        if(reps>25)reps=25;
        for(int job=0;job<4;job++){
            const char *names[]={"gets","rows","peers","each"};
            char label[32];snprintf(label,sizeof label,"%s%d",names[job],n);
            for(int j=0;j<reps;j++) {
                uint64_t t=stamp();
                if(job==2){
                    int *ids=malloc(n*sizeof *ids);assert(ids);
                    num(PEERS,1,n);
                    for(int i=0;i<n;i++){row(PEERS);ids[i]=col(PEERS,0);}
                    done(PEERS);
                    for(int i=0;i<n;i++)assert(ids[i]==(nm-i)%nc);
                    free(ids);
                } else {
                    Message *a=malloc((job==3?1:n)*sizeof *a);assert(a);
                    if(job)num(LATEST,1,n);
                    for(int i=0;i<n;i++) {
                        if(!job)num(GET,1,nm-i);
                        read_message(job?LATEST:GET,a+(job==3?0:i),nm-i);
                        if(!job)done(GET);
                    }
                    if(job)done(LATEST);
                    free(a);
                }
                samples[j]=stamp()-t;
            }
            report(label,reps);
        }
    }
    memory(0,sqlite3_memory_highwater(0),0);
    disconnect_db();puts("PASS");return 0;
}
