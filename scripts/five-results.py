"""Generate Typst tables from full runs only. Keep each engine's peaks separate."""
from pathlib import Path
from statistics import median
import csv
root=Path(__file__).resolve().parents[1]
engines=['c','lua','sqlite','lmdb','tree']
names=['C SQL','Lua SQL','LP SQLite','LP LMDB','LP Tree']
ops=['contacts','messages','jobs','get','phone','latest20','update','enqueue','react']
labels=['25 contacts','25 messages','25 jobs + ack','Message ID','Phone index','Latest 20','Flag update','Enqueue','Process + ack']
def records(scale):
    with (root/'build/five'/f'{scale}.csv').open() as f: return list(csv.DictReader(f))
def table(headers,rows,widths):
    def row(r): return ','.join('['+str(x)+']' for x in r)+','
    return '#table(columns: ('+widths+'),\n'+row(['*'+v+'*' for v in headers])+'\n'+'\n'.join(row(r) for r in rows)+'\n)\n'
out=['#import "style.typ": note']
summary=['#import "style.typ": accent, ink', """
#let bar(name, fraction, value, highlight) = grid(
  columns: (74pt,1fr,67pt), gutter: 8pt,
  align: (left+horizon, left+horizon, right+horizon),
  text(size: 10pt, name),
  rect(height: 9pt, width: fraction*100%,fill: if highlight {accent} else {ink}),
  text(size: 10pt, value))
"""]
for scale in ('base','large'):
    data=records(scale)
    assert len(data)==225
    def values(e,op,col):
        matches=[r for r in data if r["engine"]==e and r["operation"]==op]
        assert sorted(int(x['trial']) for x in matches)==list(range(1,6))
        assert sorted(int(x['order']) for x in matches)==list(range(1,6))
        return [int(x[col]) for x in matches]
    def mid(e,op,col="p50_ns"): return median(values(e,op,col))
    def metric(e,col): return mid(e,'get',col)
    def totals(e): return [sum(t)/1e6 for t in zip(*(values(e,op,'total_ns') for op in ops))]
    summary.append('== '+scale.capitalize()+' dataset')
    for label, nums, unit in [
        ('Median total time across timed operations', [median(totals(e)) for e in engines], 'ms'),
        ('Median peak resident memory', [metric(e,'rss_bytes')/2**20 for e in engines], 'MiB')]:
        summary.append('*'+label+'*')
        for i,v in enumerate(nums):
            summary.append(f'#bar("{names[i]}",{v/max(nums):.6f},"{v:,.2f} {unit}",{"true" if i==2 else "false"})')
    out+=['#pagebreak()', '= '+scale.capitalize()+' workload',
          'Latency in microseconds. Each cell is the median of five within-run percentiles. LP denotes LuaPersist. A batch contains 25 records. The job batch also executes one acknowledgement transaction.']
    for col,q in [('p50_ns','Median latency'),('p95_ns','95th percentile')]:
        out+=['== '+q,table(['Operation',*names],[[label,*[f"{mid(e,op,col)/1000:.2f}" for e in engines]] for label,op in zip(labels,ops)],'1.4fr,1fr,1fr,1fr,1fr,1fr')]
    out+=['The raw CSV contains maxima, total timed nanoseconds and sample counts per trial. Timings include checking the returned fields. Setup, closing, recovery and the final audit are outside the operation timers.']
    out+=['#pagebreak()', '= '+scale.capitalize()+' overhead and memory',
          '== End-to-end ratios for the SQLite paths',
          'Ratios divide median latencies. The final column subtracts direct Lua SQL from LP SQLite in microseconds. A ratio below one indicates lower latency.']
    overhead=[]
    for label,op in zip(labels,ops):
        c,l,p=(mid(e,op) for e in engines[:3])
        overhead.append([label,f"{l/c:.2f}×",f"{p/l:.2f}×",f"{p/c:.2f}×",f"{(p-l)/1000:+.2f}"])
    out.append(table(['Operation','Lua / C','LP / Lua','LP / C','Δ µs'],overhead,'1.4fr,1fr,1fr,1fr,1fr'))
    rows=[]
    for n,e in zip(names,engines):
        ram=values(e,'get','rss_bytes')
        lua=metric(e,'lua_bytes')
        sql=metric(e,'sqlite_bytes')
        rows.append([n,f"{median(ram)/2**20:.2f}",f"{max(ram)/2**20:.2f}",
                     f"{lua/1024:.1f}" if lua else '–',f"{sql/1024:.1f}" if sql else '–',
                     f"{metric(e,'file_bytes')/2**20:.2f}"])
    out+=['== Resource use',
          'RSS is process peak resident memory in MiB, shown as the median and maximum of five runs. Lua and SQL are median allocator peaks in KiB. File is median final main database size in MiB.',
          table(['Path','RSS','Max RSS','Lua','SQL','File'],rows,'1.25fr,1fr,1fr,1fr,1fr,1fr')]
    out.append(f"The tree reached {max(values('tree','get','tree_dirty_pages'))*4} KiB of dirty page payload in addition to the 64 KiB read cache, 32 KiB allocation map and control structures. LMDB reserves 256 MiB of virtual address space. Resident mapped pages can contribute to RSS. Missing entries indicate an allocator outside that path.")
    out+=['== Timed trace, milliseconds',
          table(['Run',*names],[[label,*[f"{func(totals(e)):,.1f}" for e in engines]] for label,func in [('Min',min),('Median',median),('Max',max)]],'1fr,1fr,1fr,1fr,1fr,1fr'),
          'Per-run sums of the nine operation totals. Bulk writes dominate this mix. The ranges overlap, so small differences between C and Lua should be treated cautiously.']
(root/'docs/five-summary.typ').write_text("\n".join(summary)+"\n")
control=records("control")
assert len(control)==18
rows=[]
for layer,label in [('encoded','Encoded KV read'),('decoded','KV read + decode'),('collection','Collection get')]:
    group=[r for r in control if r['layer']==layer]
    assert len(group)==6
    rows.append([label,*[f"{median(int(r[c]) for r in group)/1000:.2f}" for c in ('p50_ns','p95_ns')]])
out+=['#pagebreak()','= Where the read time goes',
      '== Same SQLite keys, same records',
      'This follow-up uses a single LuaPersist SQLite store with 10,000 messages. Six rounds rotate three paths. Each path opens and closes a read transaction for each of 500 dispersed IDs. Use these numbers to separate the cost of producing a Lua record from the cost of fetching its bytes.',
      table(['Path','p50 µs','p95 µs'],rows,'1.7fr,1fr,1fr'),
      'The first path checks the encoded length. The second also decodes and checks the returned fields. The third calls the public collection method, including its coroutine and error boundary. Use differences as estimates. Allocation, garbage collection and cache effects interact.',
      '== Why the twenty-row view costs more',
      'The relational query orders by the timestamp index and returns twenty complete records through one prepared statement. LuaPersist traverses secondary keys, resolves primary records individually and decodes each record in Lua. Its SQLite adapter seeks again on every cursor step. The two implementations perform different amounts of work for the same visible result.',
      '== Engineering priorities',
      '+ Batch index traversal and row retrieval inside the provider for ordered windows. Keep the same result checks and transaction lifetime.',
      '+ Profile decoding and allocation using the same-store control. Compare a typed projection with full-record materialization.',
      '+ Retain full journal and chain handling on writes. Compare application-specific relational views with LuaPersist before changing the handset storage policy.',
      '#note[These host measurements support API design. Repeat on NuttX with verified numeric widths, application memory budgets and representative media before choosing the handset provider.]']
(root/'docs/five-tables.typ').write_text('\n'.join(out)+'\n')
