"""Rotate policy order for each storage format and deletion distribution."""
from pathlib import Path
import subprocess,csv,tempfile,statistics,sys
out=Path('build/reclaim')
dest=out/'results.csv'
policies=['base','merge','idle','both']
names=['Control','Merge only','Idle only','Both']
if '--tables' not in sys.argv:
    with dest.with_suffix('.partial').open('w') as f:
        w=csv.writer(f,lineterminator='\n')
        w.writerow(('trial mode pattern policy phase count total_ns p50_ns p95_ns max_ns initial file live previous reusable merges trims written syncs tree_live tree_peak tree_growth lua_growth lua_peak rss retained').split())
        for trial in range(8):
            for mode in ['classic','lz4']:
                for pattern in ['purge','scattered']:
                    k=trial%4
                    for policy in policies[k:]+policies[:k]:
                        with tempfile.TemporaryDirectory(dir=out) as tmp:
                            args=[out/'runner','spec/reclaim/bench.lua',Path(tmp)/'db',mode,policy,pattern]
                            lines=subprocess.check_output(args,text=True,timeout=45).splitlines()
                            assert lines[-1]=='PASS'
                            samples=[line.split() for line in lines if line.startswith('PHASE')]
                            assert len(samples)==(2 if policy in ('idle','both') else 1)
                            metrics={tuple(r[:2]):r[2:] for r in csv.reader(lines) if r[0] in ('TIME','ALLOC')}
                            rss=next(x.split(',')[1] for x in lines if x.startswith('MEM,'))
                            kept=next(x.split(',')[1] for x in lines if x.startswith('KEPT,'))
                            for _,phase,*space in samples:
                                a=metrics['ALLOC',phase]
                                w.writerow([trial+1,mode,pattern,policy,phase,*metrics['TIME',phase],*space,a[0],a[7],rss,kept])
            print('PASS trial',trial+1,flush=True)
    dest.with_suffix('.partial').replace(dest)
with dest.open() as f: data=list(csv.DictReader(f))
assert len(data)==192
def table(name,header,rows):
    lines=['#table(columns:(1fr,'+'auto,'*(len(header)-1)+'),inset:4pt,']
    for row in [header]+rows: lines.append(','.join('['+str(x)+']' for x in row)+',')
    Path('docs/reclaim-'+name+'.typ').write_text('\n'.join(lines+[')','']))
for mode in ['classic','lz4']:
    perf,mem=[],[]
    for pattern,label in [('purge','Purge'),('scattered','Half')]:
        for policy,name in zip(policies,names):
            byphase={phase:[r for r in data if (r['mode'],r['pattern'],r['policy'],r['phase'])==(mode,pattern,policy,phase)] for phase in ('idle','delete')}
            assert len(byphase['delete'])==8
            last=byphase['idle'] or byphase['delete']
            def m(k,scale=1024,rows=last,digits=1):
                if not rows:return '–'
                return f"{statistics.median(int(r[k]) for r in rows)/scale:.{digits}f}"
            def total(k):
                values=[sum(int(rows[i][k]) for rows in byphase.values() if rows) for i in range(8)]
                return statistics.median_low(values)
            a,b=byphase['delete'],byphase['idle']
            title=label+' / '+name
            perf.append([title,m('file'),m('live'),m('total_ns',1e6,a,2),m('total_ns',1e6,b,2),
                m('p95_ns',1000,b,0),round(total('written')/1024,1),total('syncs')])
            mem.append([title,m('tree_peak',1024,a),m('tree_peak',1024,b),m('lua_peak',1024,a),m('lua_peak',1024,b),m('retained'),m('rss',1048576,last,2)])
    table(mode,['Policy','File','Live','Del ms','Idle ms','p95 µs','Writes','Syncs'],perf)
    table(mode+'-mem',['Policy','Tree D','Tree I','Lua D','Lua I','Kept','RSS'],mem)
