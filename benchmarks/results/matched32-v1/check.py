from pathlib import Path
import csv,statistics as st
for name in ('base','large'):
    allrows=list(csv.DictReader(open('bulk-'+name+'.csv')))
    print(name)
    summary=list(csv.DictReader(open(name+'-summary.csv')))
    assert len(summary)==7
    for key in ('aes','c'):
        rows=[r for r in allrows if r['engine']==key]
        timed=[]
        for trial in range(1,8):
            block=[r for r in rows if r['trial']==str(trial)]
            t=sum(int(r['total_ns']) for r in block)
            load=sum(int(r['total_ns']) for r in block[:3])
            timed.append((t/1e6,load/1e6,(t-load)/1e6))
        print(key,'total, load, other (ms)',[tuple(round(k,2) for k in x) for x in timed])
        print('median load share',st.median(l/t for t,l,_ in timed))
        assert st.median(t for t,l,v in timed)==float(summary[0 if key=='aes' else 1]['ms'])
    for op in ['get_us','random_us','random_p95_us','random_ms','get_ms','latest20_us','phone_us','update_us','rss_MiB','file_MiB','ms']:
        a,c=[float(v[op]) for v in summary[:2]]
        print(op,round(a,3),round(c,3),round((a/c-1)*100,2),'%')
