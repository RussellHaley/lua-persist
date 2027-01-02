"""Validate all samples before rendering or publishing. No benchmark rerun is required."""
from collections import defaultdict
import csv, json, re, statistics, subprocess, sys
from pathlib import Path
from run import check, counts, digest, schedule, DEPENDENCIES, MODULES, FIELDS, SIZES

PUBLISHED=Path('benchmarks/results/latest')
LABEL={'aes':'LP LZ4 + AES','mbedtls':'LP LZ4 + Mbed TLS','c':'C SQLite','lua':'Lua SQLite','sqlite':'LP SQLite',
       'lmdb':'LP LMDB','compact':'LP Native','lz4':'LP LZ4'}
def order(contract):
    encrypted=['aes'] if contract==2 else ['mbedtls','aes']
    return [*encrypted,'c','lua','sqlite','lmdb','compact','lz4']

def label(engine,contract):
    return 'LP LZ4 + OpenSSL' if engine=='aes' and contract==3 else LABEL[engine]
GROUPS=[
 ('Reads, µs',['get','random','latest20','phone','peers20'],['Single','Random','Last 20','Phone','20 IDs']),
 ('Read groups, µs',['random100','many100','seq1000','many1000'],['100 gets','100 batch','1k gets','1k batch']),
 ('Create, µs',[],[]),('Update, µs',[],[]),('Delete, µs',[],[])]
for group,op in zip(GROUPS[2:],['create','edit','delete']):
    group[1].extend(op+suffix for suffix in ('1','20','100','100serial','1000'))
    group[2].extend(['Single','20','100','100 serial','1,000'])

def validate(folder):
    meta=json.loads((folder/'environment.json').read_text())
    check(not (folder/'trials.partial').exists(),'unfinished run, refusing stale results')
    path=folder/'trials.csv'
    contract=meta['contract']
    check(contract in (2,3) and digest(path)==meta['sha256'],'contract or data checksum mismatch')
    if contract==3:
        check(meta['dependencies']=={name:rev for name,(_,rev) in DEPENDENCIES.items()},'dependency provenance')
        check(set(meta['modules'])==set(MODULES) and all(re.fullmatch('[0-9a-f]{64}',h)
              for h in meta['modules'].values()),'module provenance')
    engines,sizes,reps=schedule(contract,meta['mode'])
    stats=defaultdict(list)
    with path.open() as stream:
        reader=csv.DictReader(stream)
        check(reader.fieldnames==FIELDS,'unexpected schema')
        for size in sizes:
            for t in range(reps):
                for position,e in enumerate(engines[t:]+engines[:t]):
                    memory=None
                    for op,n in counts(size).items():
                        row=next(reader,None)
                        check(row and None not in row and [row[k] for k in FIELDS[:6]]==
                              [size,str(t+1),str(position+1),e,op,str(n)],(size,t,e,op,'incomplete or reordered'))
                        v={k:int(row[k]) for k in FIELDS[6:]}
                        check(0<v['p50_ns']<=v['p95_ns']<=v['p99_ns']<=v['max_ns']<=v['total_ns']
                              <=v['max_ns']*n and min(v.values())>=0,op)
                        check(v['file_bytes'] and v['rss_bytes'] and (v['lua_bytes']>0)==(e!='c')
                              and (v['sqlite_bytes']>0)==(e in ('c','lua','sqlite'))
                              and (v['native_peak']>0)==(e in ('aes','mbedtls','compact','lz4')),e)
                        m=[v[k] for k in FIELDS[11:]]
                        check(memory is None or memory==m,'inconsistent process metrics')
                        memory=m
                        stats[size,e,op].append(v)
        check(next(reader,None) is None,'unexpected extra row')
    result={}
    for (size,e,op),rows in stats.items():
        med={k:(max if k=='max_ns' else statistics.median)(r[k] for r in rows) for k in rows[0]}
        med['groups_per_second']=round(counts(size)[op]*1e9/med['total_ns'],2)
        med['min_total_ns']=min(r['total_ns'] for r in rows)
        med['max_total_ns']=max(r['total_ns'] for r in rows)
        baseline='aes' if contract==2 else 'mbedtls'
        med['relative_to_encrypted']=round(med['p50_ns']/statistics.median(
            r['p50_ns'] for r in stats[size,baseline,op]),4)
        result.setdefault(size,{}).setdefault(e,{})[op]=med
    return meta,result

def table(title,headers,values,md,contract):
    engines=order(contract)
    # Compare displayed values so ties at the published precision share emphasis.
    rows=[values(e) for e in engines]
    def number(cell):
        return float(cell.replace(',', ''))
    for j,column in enumerate(zip(*rows)):
        available=[number(v) for v in column if v!='–']
        best=(max if headers[j]=='Gets/s' else min)(available) if available else None
        mark='**' if md else '*'
        for row,v in zip(rows,column):
            if v!='–' and number(v)==best:row[j]=mark+v+mark
    rows=[[label(e,contract),*row] for e,row in zip(engines,rows)]
    if md:
        return '\n'.join(['#### '+title,'','| Path | '+' | '.join(headers)+' |',
                 '|---|'+'---:|'*len(headers),*['| '+' | '.join(row)+' |' for row in rows]])+'\n'
    rows.insert(0,['Path',*headers])
    return '== '+title+'\n#table(columns:(1.55fr,'+'1fr,'*len(headers)+'),align:(left,'+'right,'*len(headers)+'),\n'+'\n'.join(
        ''.join('[*'+v+'*],' if i==0 else '['+v+'],' for v in row) for i,row in enumerate(rows))+')\n'

def tables(data,contract,md=False):
    parts=[]
    for title,ops,headers in GROUPS:
        parts.append(table(title,headers,lambda e:[f"{data[e][o]['p50_ns']/1000:,.2f}" for o in ops],md,contract))
    parts.append(table('Random single reads, µs',['P50','P95','P99','Worst'],lambda e:[
        f"{data[e]['random'][k+'_ns']/1000:,.2f}" for k in ('p50','p95','p99','max')],md,contract))
    if contract==3:
        parts.append(table('Random batches of 100, µs',['P50','P95','P99','Worst'],lambda e:[
            f"{data[e]['many100'][k+'_ns']/1000:,.2f}" for k in ('p50','p95','p99','max')],md,contract))
    def resources(e):
        row=data[e]['get']
        return [f'{row[k]/div:,.2f}' if row[k] else '–' for k,div in (
            ('rss_bytes',2**20),('lua_bytes',1024),('sqlite_bytes',1024),('native_peak',1024),
            ('file_bytes',2**20))]
    parts.append(table('Resources per process',['RSS MiB','Lua KiB','SQL KiB','Tree KiB','Disk MiB'],resources,md,contract))
    return parts

def render(meta,results):
    contract=meta['contract']
    origin=f"Contract v{contract} · {meta['utc'][:10]} · {meta['cpu']} · {meta['revision'][:10]}"+(' (modified)' if meta['dirty'] else '')
    guide=(('Times are medians of trial medians per whole group. ' if contract==2 else
            'Times are per whole group. Each percentile is the median of that percentile across trials. ')
           +'Single uses dispersed keys. '
           'Last 20 retrieves the newest full rows. Both random-100 paths use identical IDs. '
           'Writes of 100 and 1,000 use commits of 25. Serial commits every row. '
           +('Only LP LZ4 + AES is encrypted. ' if contract==2 else
             'Mbed TLS and OpenSSL both use AES-256-GCM with LZ4. Mbed TLS is the ratio baseline. ')
           +'Repeated message bodies favor compression. Bold marks the best available value in each column.')
    md=[origin,guide]
    typ=['#import "../../docs/style.typ": *',f'#show: template.with("Matched CRUD",version:"LPS3 / v{contract}")',
         '#set table(inset:3.5pt,stroke:(bottom:0.4pt + rgb("#c8d8d8")),fill:(_,y)=>if y==0 {rgb("#eaf5f2")})','#show table: set text(size:9pt)']
    for size,data in reversed(list(results.items())):
        title=f'{SIZES[size][1]:,} messages'
        if size=='large':md+=['### '+title,*(t.rstrip() for t in tables(data,contract,True))]
        t=tables(data,contract)
        typ+=['= '+title,'#note['+origin+']',guide,*t[:3],'#pagebreak()','= '+title+' · mutations and resources',*t[3:],
              'Peaks overlap RSS. Disk is the final logical data file after deletes. A dash marks an unavailable component. The bounded owner reserves 384 KiB. Host RSS includes runtime and library pages. Worst is the maximum over all trials.','#pagebreak()']
    typ+=['= Relative latency and throughput',
          'Ratios divide the row’s median latency by encrypted native LuaPersist for the same operation. Below 1.00 means less time. Random throughput includes slow reads across the complete 4,000-get sequence.']
    for size,data in reversed(list(results.items())):
        def ratios(e):
            row=data[e]
            cols=['get','latest20','random100','many100']
            return [f"{row[k]['relative_to_encrypted']:.2f}" for k in cols]+[f"{row['random']['groups_per_second']:,.0f}"]
        typ.append(table(f'{SIZES[size][1]:,} messages',['Single','Last 20','100 gets','100 batch','Gets/s'],ratios,False,contract))
    typ+=['== Additional measurements',
          'The summary JSON records minimum and maximum whole-phase times, component peaks and counts per second. Native bytes issued include metadata and journal activity. SQL and LMDB write measurements are unavailable on this host path. Absolute file size measures logical extent after deletion.',
          f'Run the independent SDK lifecycle workload to examine forced collection, observation, authorization, bounded compaction and cache purges. Those timings are outside the {"seven" if contract==2 else "eight"}-engine contract.',
          '#pagebreak()','= Reading these results',
          f'The full run rotates all {"seven engines through seven" if contract==2 else "eight engines through eight"} positions at each size. Quick and scale are single-round checks. Fresh processes use private stores and disposable encryption keys. Each phase of the CRUD extension closes and reopens the store for verification outside the timed interval.',
          'Latest 20 measures descending retrieval. Write groups touch new test records. Updates change the read flag. Deletes remove the same IDs. A random-100 batch uses one read transaction. The 1,000-row batch uses four groups of 250.',
          'A one-sample bulk phase cannot estimate a tail. The raw CSV includes counts, per-process percentiles, elapsed times and measured native writes. The summary adds groups per second. Garbage collector pauses and cross-provider write amplification are unavailable in this contract. See benchmarks/specification.typ for detailed limitations.',
          '#raw('+json.dumps(json.dumps({k:meta[k] for k in ('mode','revision','os','cpu','libraries','compiler','utc','sha256')},indent=2))+',block:true)']
    md+=['Peak allocator components overlap RSS. Disk is final logical size. [Full trial data](benchmarks/results/latest/trials.csv) · [Method](benchmarks/specification.typ) · [Typst](benchmarks/reports/latest.typ)']
    return '\n'.join(typ)+'\n','\n\n'.join(md)+'\n'

def compare(meta,stats):
    old,prev=validate(PUBLISHED)
    fields=['contract','mode','cpu','os','compiler','libraries','fixture','sources','python']
    if meta['contract']==3: fields.append('dependencies')
    for field in fields:
        check(old[field]==meta[field],f'incompatible {field}')
    for size in stats:
        for e in order(meta['contract']):
            for op,v in stats[size][e].items():
                for metric in ('p50_ns','p95_ns','total_ns','rss_bytes','file_bytes'):
                    if metric in ('rss_bytes','file_bytes') and op!='get':continue
                    change=v[metric]/prev[size][e][op][metric]-1
                    print(size,e,op,metric,f'{change:+.1%}', 'review' if change>0.1 else '')

def main(action,folder):
    meta,stats=validate(folder)
    check(action in ('compare','render','check','publish','publish-new-series'),action)
    if action in ('publish','publish-new-series','check'):
        check(meta['mode']=='full' and not meta['dirty'],'only clean full runs are publishable')
    if action=='compare':
        return compare(meta,stats)
    out=Path('build/report-check' if action=='check' else 'build/reports')
    out.mkdir(parents=True,exist_ok=True)
    typ,md=render(meta,stats)
    src=out/'latest.typ'
    src.write_text(typ)
    subprocess.run(['typst','compile','--root','.',src,out/'latest.pdf'],check=True)
    summary=json.dumps(stats,sort_keys=True,indent=2)+'\n'
    (out/'summary.json').write_text(summary)
    if action in ('publish','publish-new-series','check'):
        readme=Path('README.md')
        before,after='<!-- benchmark:start -->','<!-- benchmark:end -->'
        head,body=readme.read_text().split(before)
        _,tail=body.split(after)
        files={readme:head+before+'\n\n'+md+'\n'+after+tail,
               Path('benchmarks/reports/latest.typ'):typ,PUBLISHED/'summary.json':summary}
        for name in ('trials.csv','environment.json'):
            files[PUBLISHED/name]=(folder/name).read_text()
        if action=='check':
            for path,value in files.items():check(path.read_text()==value,f'stale {path}')
        else:
            if (PUBLISHED/'environment.json').exists():
                previous=json.loads((PUBLISHED/'environment.json').read_text())
                if action=='publish-new-series':
                    check(meta['contract']==3,'expected a v3 full run')
                    if previous['contract']==2:
                        archive=Path('benchmarks/results/matched-v2')
                    else:
                        # The 0.7 release keeps the v3 schedule but changes the SDK and catalog setup.
                        check(previous['revision']=='ae23c1c1de97d3d9fbff9d841c87b6ddb647d0b4'
                              and previous['sources']!=meta['sources'],'unsupported series transition')
                        check(previous['dependencies']==meta['dependencies'],'incompatible transition dependencies')
                        archive=Path('benchmarks/results/matched-v3-ae23c1c')
                    archived,_=validate(archive)
                    check(archived==previous and digest(archive/'trials.csv')==digest(PUBLISHED/'trials.csv')
                          and digest(archive/'summary.json')==digest(PUBLISHED/'summary.json'),
                          'archive current evidence before transition')
                    for key in ('mode','fixture','cpu','os','compiler','libraries','python'):
                        check(meta[key]==previous[key],f'incompatible transition {key}')
                else:
                    keys=['contract','fixture','sources','cpu','os','compiler','libraries','python']
                    if meta['contract']==3: keys.append('dependencies')
                    for key in keys:
                        check(meta[key]==previous[key],f'{key} changed, establish a new series')
            if meta['contract']==3:
                from run import source_hashes
                check(source_hashes()==meta['sources'],'changed benchmark sources')
            else:
                for path,sha in meta['sources'].items():check(digest(path)==sha,f'changed {path}')
            subprocess.run(['git','diff','--exit-code',meta['revision'],'--','native','persist','platform/host','benchmarks/workloads','benchmarks/run.py'],check=True)
            PUBLISHED.mkdir(parents=True,exist_ok=True)
            for path,value in files.items():path.write_text(value)
    print('PASS',action,meta['mode'],out/'latest.pdf')
if __name__=='__main__':
    main(sys.argv[1],Path(sys.argv[2]))
