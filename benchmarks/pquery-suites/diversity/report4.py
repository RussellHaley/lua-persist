"""Validate Suite 4 and build a portable comparison table and offline explorer."""
import argparse,csv,json,math,hashlib
from collections import defaultdict,Counter
from pathlib import Path
from statistics import median
from fixture import verify,sha,HERE,save

ARMS=['mbedtls','openssl','sqlite']
def read(p):return json.loads(p.read_text())
def rows(p):
    with p.open() as f:return list(csv.DictReader(f))
def key(x):return (x['dataset'],int(x['size']),x['case'])
def emit(p,values):
    with p.open('w') as f:
        w=csv.DictWriter(f,fieldnames=list(values[0]))
        w.writeheader()
        w.writerows(values)
def latency(data):
    times=sorted(int(r['ns']) for r in data)
    assert times and min(times)>0
    return dict(median_ns=median(times),p95_ns=times[math.ceil(.95*len(times))-1],
                p99_ns=times[math.ceil(.99*len(times))-1],rate=1e9*len(times)/sum(times))
def summarize(folder,fixtures):
    env=read(folder/'environment.json')
    samples=defaultdict(list); counters=defaultdict(list)
    for r in rows(folder/'samples.csv'):samples[(*key(r),r['arm'])].append(r)
    for r in map(json.loads,(folder/'counters.jsonl').read_text().splitlines()):
        counters[(*key(r),r['arm'])].append(r['counters'])
    results={}
    for size in env['sizes']:
        for ds in env['datasets']:
            source=fixtures/ds/str(size)
            verify(source)
            assert env['fixtures'][ds+'/'+str(size)]==sha(source/'manifest.json')
            for op,case in read(source/'cases.json').items():
                if env['only'] and op not in env['only']:continue
                k=(ds,size,op)
                digest=hashlib.sha256(','.join(map(str,case[1])).encode()).hexdigest()
                trial=env['trials']
                write=len(case)==3
                rec=dict(dataset=ds,size=size,case=op,kind='write' if write else 'read',trials=trial,
                         items=len(case[1]),result_sha256=digest)
                for arm in ARMS:
                    v=samples.pop((*k,arm))
                    assert all(r['result_sha256']==digest for r in v)
                    phases=(['write']*trial if write else ['first']+['warm']*trial+([] if arm=='sqlite' else ['stats']))
                    assert [r['phase'] for r in v]==phases,(k,arm)
                    timed=[x for x in v if x['phase'] in ('write','warm')]
                    assert [int(x['trial']) for x in timed]==list(range(1,trial+1))
                    normal=[x for x in v if x['phase']!='stats']
                    m=latency(timed)
                    m['first_ns']=None if write else int(v[0]['ns'])
                    for metric in ('rss_B','sqlite_B','peak_B','native_B','retained_B','file_B','reads','hits','evictions','written_B','syncs'):
                        valid=[int(x[metric]) for x in (normal if metric.endswith('_B') and metric!='written_B' else timed) if x[metric]!='']
                        m[metric]=(max(valid) if metric in ('rss_B','sqlite_B','peak_B','native_B') else median(valid)) if valid else None
                    plans=counters.pop((*k,arm))
                    assert len(plans)==(trial if write else 1)
                    plan=plans[0]
                    m['route']=' / '.join(plan['plan']) if arm=='sqlite' else plan.get('index',plan.get('route',''))
                    for metric in ('visited','primaryFetches','decodedBytes','indexSeeks','relatedProbes'):
                        m[metric]=int(plan[metric]) if plan.get(metric,'').isdigit() else None
                    rec.update({arm+'_'+k2:x for k2,x in m.items()})
                results[k]=rec
    assert not samples and not counters and len(results)==env['cases']
    return env,results
def pressure(folder,env,results,arms):
    md=read(folder/'manifest.json')
    track=defaultdict(list)
    for r in rows(folder/'samples.csv'):track[(*key(r),r['arm'])].append(r)
    for path,h in md['fixtures'].items():assert env['fixtures'][path]==h
    for k,r in results.items():
        if k[0]+'/'+str(k[1]) not in md['fixtures']:continue
        for arm in arms:
            if arm!='nuttx':assert md['bindings'][arm]==env['modules'][arm]
            sample=track.pop((*k,arm))
            assert [x['phase'] for x in sample]==(['write'] if r['kind']=='write' else ['first','warm'])
            status=sample[0]['cap_pass']
            peak=max(max(int(x['peak_B']),int(x['startup_B'])) for x in sample)
            if status=='yes':assert peak<=md['limit_B']
            r[arm+'_cap']=status
            r[arm+'_phone_B']=peak
            r[arm+'_warm_B']=int(sample[-1]['peak_B']) if r['kind']=='read' else None
            r[arm+'_live_B']=int(sample[-1]['retained_B'])
            r[arm+'_owner_B']=max(int(x['native_B']) for x in sample)
    assert not track
def build(d,fixtures):
    env,results=summarize(d/'raw',fixtures)
    for sub,arms in [('host',ARMS[:2]),('nuttx',['nuttx'])]:
        if (d/sub/'manifest.json').exists():pressure(d/sub,env,results,arms)
    if (d/'system/environment.json').exists():
        previous,old=summarize(d/'system',fixtures)
        for name in ('fixtures','trials','modules','sources'):assert env[name]==previous[name]
        for k,r in results.items():
            for a in ARMS:
                for col in ['median_ns','p95_ns','p99_ns']:
                    r[a+'_repeat_'+col]=old[k][a+'_'+col]
    if (d/'analyzed/environment.json').exists():
        meta=read(d/'analyzed/environment.json')
        assert meta['libraries']['sqlite3']==env['libraries']['sqlite3']
        for path,h in meta['fixtures'].items():assert env['fixtures'][path]==h
        alt=defaultdict(list)
        for r in rows(d/'analyzed/samples.csv'):alt[key(r)].append(r)
        plans={key(r):' / '.join(r['plan']) for r in map(json.loads,(d/'analyzed/plans.jsonl').read_text().splitlines())}
        for k,r in results.items():
            if k in alt:
                v=alt.pop(k)
                assert [x['phase'] for x in v]==['first']+['warm']*meta['trials']
                r.update({'analyzed_'+col:x for col,x in latency(v[1:]).items()})
                r['analyzed_route']=plans.pop(k)
        assert not alt and not plans
    values=list(results.values())
    for v in values:
        for k in list(v):values[0].setdefault(k,None)
    emit(d/'summary.csv',values)
    wins=Counter()
    for r in values:
        best=min(r[a+'_median_ns'] for a in ARMS)
        for a in ARMS:
            if r[a+'_median_ns']==best:wins[a]+=1
    print('Verified comparisons',len(values),'median wins including ties',dict(wins))
    template=(HERE/'explorer.html').read_text()
    data=json.dumps(dict(rows=values,env={k:env[k] for k in ('trials','libraries','platform')}),separators=(',',':')).replace('</','<\\/')
    (d/'index.html').write_text(template.replace('__SUITE_DATA__',data))
    return values
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--fixtures',type=Path,required=True)
    p.add_argument('--out',type=Path,required=True)
    a=p.parse_args()
    build(a.out,a.fixtures)
