import csv,statistics as st
from pathlib import Path
out=Path(__file__).parent
names={'aes':'Encrypted LP','c':'C SQLite','lua':'Lua SQLite','sqlite':'LP on SQLite','lmdb':'LP on LMDB','compact':'Native plain','lz4':'Native LZ4'}
ops='contacts messages jobs get phone latest20 peers20 random update enqueue react'.split()
def data(scale):
    rows=list(csv.DictReader((out/f'bulk-{scale}.csv').open()))
    assert len(rows)==7*7*11
    summary=[]
    for key,label in names.items():
        groups=[[r for r in rows if r['engine']==key and int(r['trial'])==trial] for trial in range(1,8)]
        assert sorted(int(g[0]['order']) for g in groups)==list(range(1,8))
        assert all([r['operation'] for r in g]==ops for g in groups)
        totals=[sum(int(r['total_ns']) for r in g)/1e6 for g in groups]
        original=[sum(int(r['total_ns']) for r in g if r['operation']!='random')/1e6 for g in groups]
        line=dict(path=label,ms=st.median(totals),min_ms=min(totals),max_ms=max(totals),original_ms=st.median(original))
        for i,op in enumerate(ops):
            for name,k,div in [('us','p50_ns',1000),('p95_us','p95_ns',1000),('ms','total_ns',1e6)]:
                line[op+'_'+name]=st.median(int(g[i][k]) for g in groups)/div
        for k,n,div in [('rss_bytes','rss_MiB',2**20),('lua_bytes','lua_KiB',1024),('sqlite_bytes','sql_KiB',1024),('native_peak','tree_KiB',1024),('file_bytes','file_KiB',1024),('file_bytes','file_MiB',2**20)]:
            line[n]=st.median(int(g[0][k]) for g in groups)/div
        if key=='aes':reference=groups
        if key=='c':
            for op in ['get','random','update']:
                for k in ['p50_ns','total_ns']:
                    v=[int(g[ops.index(op)][k])/int(h[ops.index(op)][k]) for g,h in zip(reference,groups)]
                    print(scale,op,k,'LP / C ratios:',*[round(x,3) for x in v])
        summary.append(line)
        print(label,*[round(line[k],3) for k in 'ms min_ms max_ms get_us random_us random_p95_us random_ms update_us latest20_us phone_us rss_MiB file_KiB'.split()])
    with (out/f'{scale}-summary.csv').open('w') as f:
        w=csv.DictWriter(f,fieldnames=summary[0].keys())
        w.writeheader()
        w.writerows(summary)
    return summary

def table(rows,titles,keys):
    fields=keys.split()
    text='#table(columns:(1.65fr,'+'1fr,'*len(fields)+'),align:(left,'+'right,'*len(fields)+'),\n'
    text+=','.join('[*'+k+'*]' for k in ['Path']+titles.split())+',\n'
    for idx,row in enumerate(rows):
        vals=[row['path']]+[f'{row[k]:,.2f}' if row[k] else '–' for k in fields]
        text+=','.join(('[*'+v+'*]' if idx==0 else '['+v+']') for v in vals)+',\n'
    return text+')\n'
for scale in ('base','large'):
    if not (out/f'bulk-{scale}.csv').exists():continue
    rows=data(scale)
    s=table(rows,'Stride Random P95 All-4k Phone Edit','get_us random_us random_p95_us random_ms phone_us update_us')
    s+='== Workload and memory\n'+table(rows,'Total RSS Lua SQL Tree Disk','ms rss_MiB lua_KiB sql_KiB tree_KiB file_MiB')
    (out/f'{scale}.typ').write_text(s)
    s=table(rows,'Contacts Msgs Jobs Last-20 Peers','contacts_us messages_us jobs_us latest20_us peers20_us')
    s+=table(rows,'Enqueue React Low High Core','enqueue_us react_us min_ms max_ms original_ms')
    (out/f'{scale}-more.typ').write_text(s)
