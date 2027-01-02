"""Validate the paired PTree study and print its Markdown tables."""
from pathlib import Path
import json, math, statistics as st, sys
from collections import defaultdict
from report import rows, highlight_best as best
lab=Path(sys.argv[1])
methods=[('current','plain'),('current','cover'),('tuned','plain'),('tuned','cover'),('tuned','compound')]
names=['Prior','Prior + cover','Tuned','Tuned + cover','Tuned + compound']
datasets=['high-cardinality','skewed','mixed']
labels={'screen_common':'First 20 · common','window_common':'All IDs · common','screen_rare':'First 20 · rare','window_rare':'All IDs · rare','screen_absent':'First 20 · absent','window_absent':'All IDs · absent','screen_common_reopened':'First 20 · reopened','preview_common':'Previews · common','preview_rare':'Previews · rare','preview_absent':'Previews · absent'}
def p95(values):
    return sorted(values)[math.ceil(len(values)*.95)-1]
def load(folder,n):
    data=lab/folder
    env=json.loads((data/'environment.json').read_text())
    assert env['trials']==n
    by=defaultdict(dict)
    raw=defaultdict(list)
    for r in rows(data/'samples.csv'):
        raw[r['dataset'],r['case'],r['sdk'],r['layout']].append(int(r['elapsed_ns']))
    for r in rows(data/'reads.csv'):
        d,k,m,l=(r[x] for x in ['dataset','case','sdk','layout'])
        ts=raw.pop((d,k,m,l))
        assert len(ts)==n and st.median(ts)==int(r['median_ns']) and p95(ts)==int(r['p95_ns'])
        if l=='cover':
            assert int(r['primary'])==((int(r['items']) if m=='tuned' else int(r['visited'])) if k.startswith('preview') else 0)
        by[d,k][m,l]=r
    assert not raw and len(by)==30 and all(set(v)==set(methods) and len({r['items'] for r in v.values()})==1 for v in by.values())
    writes=defaultdict(list)
    for r in rows(data/'writes.csv'):
        writes[r['dataset'],r['case'],r['layout']].append(r)
    assert len(writes)==108 and all([int(r['trial']) for r in values]==list(range(1,n+1)) for values in writes.values())
    return by,writes
main,writes=load('main',21)
ssl,sw=load('openssl',7)
def table(header):
    print('\n| '+' | '.join(header)+' |\n| --- |'+' ---: |'*(len(header)-1))
def row(label,values):
    print('| '+label+' | '+' | '.join(values)+' |')
def timing(d,k,method):
    return int(d[k][method]['median_ns'])
def comparison(d,k):
    return sum(int(v[methods[2]][k])<int(v[methods[0]][k]) for (_,label),v in d.items() if 'absent' not in label)
def pairs(v,fields=('median_ns','p95_ns'),arms=methods,scale=1e6,fmt='.3f'):
    columns=[best([int(v[m][field])/scale for m in arms],fmt) for field in fields]
    return [' / '.join(g) for g in zip(*columns)]
def n(x):return f'{x:,}'
assert comparison(main,'median_ns')==21 and comparison(main,'p95_ns')==20
print('''# PQuery 0.8 time windows on PTree

**Ship the planner changes first. Keep both new indexes opt-in.** The existing database improved on every non-absent median in the Mac study, with a median speedup of 1.18×. It needs no conversion or extra index writes. Of 21 non-absent p95 comparisons, 20 improved. The reopened common screen on the high-cardinality fixture moved from **0.712** to 0.726 ms.

**Choose the index for the inbox.** A covering timestamp is a good fit for a read-heavy list that filters by several fields. It eliminates primary message reads for IDs and fetches just the returned records for previews. The compact unread/time index wins when unread messages are sparse. It retains ordinary primary lookups, but walks far fewer candidates. Neither choice is free on the write path.

## Results at a glance

Each time cell shows **median / p95** in milliseconds. The best value for each measure is bold, including ties at displayed precision. “Prior” is the preceding 0.8 optimizer build. “Tuned” adds exact membership probes, unsigned word comparisons for ordered bounds and deferred message fetches. Both use the same native PTree build.

- **Plain** uses the original encrypted snapshot with no changes.
- **Cover** adds unread, contact ID and account ID to the timestamp index value. Timestamp and record ID are already available. Bodies remain in primary records.
- **Compound** adds a compact index on unread and timestamp. All original indexes stay available.

The primary run uses Mbed TLS software AES-GCM with LZ4 and 32 cache pages. On the 100K-message, 30K-contact corpus, a rare-city preview fell from 17.506 to **7.764 ms** with the cover. The same query on the previous planner with that cover took 17.848 ms. Delaying the body lookup matters.
''')
for ds in datasets:
    print('### '+{'mixed':'Mixed · 20K messages','skewed':'Skewed · 100K messages','high-cardinality':'High cardinality · 100K messages'}[ds])
    table(['Time in ms']+names)
    for case,label in labels.items():row(label,pairs(main[ds,case]))
    print()
print('''## Where the reads went

Each cell shows message primary fetches / PTree page reads on a separate observed call. Engine reads can hit the OS cache. A city plus an encoded contact ID forms a complete key in the existing city index. An exact lookup can check membership without decoding a primary contact record. Long keys retain the original fallback.

A covering ID query still visits message index entries. The common high-cardinality window still makes 21,514 related probes over 196 pages. A zero in the first column of a cell does not imply zero storage work.
''')
table(['100K high cardinality']+names)
for label in labels:row(labels[label],pairs(main[datasets[0],label],('primary','reads'),scale=1,fmt=',.0f'))
print('''
## Cost of writing

Timings include committing one transaction of 1 or 20 rows. Each case uses a fresh copy, one warmup and 21 separate timed commits, with inputs prepared before timing. Updates and deletes walk backward from the newest ID. Inserts append new IDs. Flag flips toggle unread, account edits change the account ID, moves change the timestamp, and body edits replace the 96-byte body. Reopen and value checks, index checks for surviving edited rows, and a rollback check run outside the timer.

On the high-cardinality corpus, a single flag change took about 31% longer with the covering timestamp. Account edits also touched that index. A compact compound avoids indexing the account ID but changing the flag moves a key. The byte counts below measure writes issued by PTree, independent of device-level amplification.
''')
ops=['insert','flag','account','body','move','delete']
for ds in datasets:
    print('### '+ds.title())
    table(['Commit · median / p95 ms','Plain','Cover','Compound','Mean KiB plain','Mean KiB cover','Mean KiB compound'])
    for op in ops:
        for width in [1,20]:
            vs=[writes[ds,op+'_'+str(width),m[1]] for m in methods[2:]]
            times=[[int(v['elapsed_ns'])/1e6 for v in data] for data in vs]
            vals=[' / '.join(x) for x in zip(best(list(map(st.median,times))),best(list(map(p95,times))))]
            row(op.title()+' × '+str(width),vals+best([st.mean(int(r['bytes']) for r in g)/1024 for g in vs],'.2f'))
    print()
print('''## Memory and storage

Host Lua peaks below come from a separate observed read after collection or the maximum of the measured write intervals. They include the runner, live input and retained VM state. The reported native owner peaks have a different scope. File sizes are closed encrypted stores. The cover grew the high-cardinality store by 26.4%, the compound by 4.2%.
''')
table(['Mac · tuned planner','Plain','Cover','Compound'])
for d in datasets:
    row(d+' database MiB',best([(lab/'stores'/d/(m[1]+'.db')).stat().st_size/1048576 for m in methods[2:]],'.2f'))
for f in ['lua_peak','lua_growth','native_peak']:
    row('Read · '+f.replace('_',' ').replace('lua','Lua')+' KiB',best([max(int(v[m][f]) for v in main.values())/1024 for m in methods[2:]],'.1f'))
    row('Write · '+f.replace('_',' ').replace('lua','Lua')+' KiB',best([max(int(r[f]) for (ds,k,l),rs in writes.items() if l==m[1] for r in rs)/1024 for m in methods[2:]],'.1f'))
print('''
### Phone-format bytecode on NuttX

The U5 reference build already compiles LuaPersist using Lua 5.4.8. It keeps names and line information. The compiler calls `lua_dump` with its strip flag set to zero. The handset loader test checks the name `_ENV`. The Mac command `luac -s` produces stripped bytecode and should stay out of this deployment path.

This isolated RAM32 simulator trial used the handset compiler, preloaded 40 LuaPersist development modules with the tuner excluded, and verified the environment name. Each configuration booted once per GC mode, checked the ordered results against the TSV oracle and streamed results one page at a time. Retained values follow two full collections. The page values are the largest observations just after a page returned, before any explicit collection. They can miss peaks within a page.
''')
def sim(name):
    result=[]
    for line in (lab/name).read_text().splitlines():
        x=line.split()
        if not x:continue
        if x[0]=='chunks': result.append({'bytes':int(x[2]),'max':0,'native':0})
        elif x[0]=='retained':result[-1][x[1]]=float(x[2])
        elif x[0]=='case':
            result[-1]['max']=max(result[-1]['max'],float(x[-2]))
            result[-1]['native']=max(result[-1]['native'],int(x[-1])/1024)
    assert len(result)==4 and (lab/name).read_text().count('WINDOW PASS')==4
    return result
normal=sim('sim.log')
paced=sim('pace.log')
table(['RAM32 simulator','Prior plain','Tuned plain','Tuned cover','Tuned compound'])
for label,k in [('Unstripped chunks, bytes','bytes'),('Preload KiB','preload'),('After open KiB','open'),('Retained at end KiB','end'),('Largest page observation KiB','max'),('Native peak KiB','native')]:
    row(label,best([r[k] for r in normal],',d' if k=='bytes' else '.2f'))
row('Largest page observation with collection KiB',best([r['max'] for r in paced],'.2f'))
print('''
**The previous 512 KiB pilot covered a smaller configuration.** The 40 unstripped modules alone used about 607 KiB of Lua heap here. The new code added 1,354 bytes of bytecode and about 1.8 KiB of retained heap at preload. Explicit collection between pages lowered the largest sampled heap, with possible pause costs. It is a separate diagnostic and the SDK does not change the host’s GC settings.

This trial used an SDK-only simulator with a retained PTree binary, synthetic data and trusted reads. The handset service, scoped grants, physical RAM banks, on-device latency and power use remain unqualified. No handset pin was changed.

## Method and cross-checks

The Mac runner verified all saved fixture hashes. All nine stores were reopened and every primary record was compared to its TSV source. Each case used a private copy. A screen requests up to 20 IDs, a preview requests the corresponding IDs and bodies, and the whole window drains the latest quarter of the timestamp range. The order is timestamp descending then ID descending. Each storage slice visits up to 128 outer candidates. An empty slice with a continuation must be resumed. The absent city has no matching contacts. Some rare screens exhaust the interval before reaching 20.

The runner checked exact ordered IDs and preview bytes on every timed call and separate observed calls. Arms rotated by case. Reopens and collection before each sample ran outside the timer. There were 3,150 timed reads and 2,268 timed write transactions in the primary run. The OpenSSL cross-check added 1,050 reads and 756 transactions at seven repeats. The p95 is the nearest rank. The OS cache was uncontrolled. These are local development results. The earlier SQLite comparison was not repeated here. The portable tests, six-provider host verification, source and bytecode packaging and 240-summary 1K CRUD smoke check passed. The new developer guide example ran successfully.
''')
table(['Non-absent median wins among tuned layouts','Plain','Cover','Compound'])
for title,data in [('Mbed TLS',main),('OpenSSL',ssl)]:
    top=[min(methods[2:],key=lambda m:timing(data,k,m)) for k in data if 'absent' not in k[1]]
    row(title,best([top.count(m) for m in methods[2:]],'d',True))
print('''
The OpenSSL check favored the compact compound on 20 of 21 non-absent cases. Index choice depends on both the workload and platform. Check a representative inbox before committing to a schema migration. Keep the existing provider name `tree` in code. PTree is the engine name.
''')
