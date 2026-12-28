"""Render the random-100 study from validated v2 evidence."""
from pathlib import Path
from report import validate

root=Path('benchmarks/results/random100')
names=['baseline','rejected-wrapper','rejected-native','branch-unrestricted','branch-point']
data={name:validate(root/name)[1] for name in names}
data['published']=validate(Path('benchmarks/results/matched-v2'))[1]

def table(headers,rows):
    return '#table(columns:'+str(len(headers))+',\n'+''.join('[*'+str(x)+'*],' for x in headers)+'\n'+ '\n'.join(''.join('['+str(x)+'],' for x in row) for row in rows)+')'

lines=['#import "../docs/style.typ": *',
       '#show: template.with("Random 100 read study",version:"LPS3 / v2")',
       '= Outcome',
       'No optimization was adopted. Branch preference improved the 100k random batch but reduced performance at 10k. The original cache policy remains in place. All measurements use the same host and v2 workload. Each full run contains 98 fresh processes and 2,940 operation summaries.',
       '== Random 100',
       'Times are microseconds per batch. P50 and P95 are medians of trial percentiles. Total is milliseconds for 40 batches. Groups per second use median elapsed time. The published row is a fresh run of the original implementation.']
for size,title in [('base','10k messages'),('large','100k messages')]:
    lines+=['=== '+title]
    rows=[]
    for name in [*names,'published']:
        r=data[name][size]['aes']['many100']
        rows.append([name, f"{r['p50_ns']/1000:.2f}",f"{r['p95_ns']/1000:.2f}",
                     f"{r['total_ns']/1e6:.2f}",f"{r['groups_per_second']:.0f}"])
    lines+=[table(['Run','P50','P95','Total ms','Groups/s'],rows)]
lines+=['#pagebreak()','= Regression controls',
        'The table compares the fresh baseline with the final unchanged implementation. Individual runs include host variation. The branch variants above changed cache eviction and affected other operations as well.']
for size,title in [('base','10k messages'),('large','100k messages')]:
    rows=[]
    for op in ['get','random','latest20','random100','many100','many1000','create100','edit100','delete100']:
        a,b=(data[n][size]['aes'][op] for n in ['baseline','published'])
        rows.append([op,*[f"{a[k]/1000:.2f} / {b[k]/1000:.2f}" for k in ['p50_ns','p95_ns']],
                     f"{a['total_ns']/1e6:.2f} / {b['total_ns']/1e6:.2f}"])
    lines+=['== '+title,table(['Operation','P50 µs before / after','P95 µs before / after','Total ms before / after'],rows)]
lines+=['#pagebreak()','= Memory and limitations',
        'Process peaks overlap. Lua and native are allocator components. RSS includes runtime and library pages. Bytes are reported per process.']
rows=[]
for size in ['base','large']:
    a,b=(data[n][size]['aes']['get'] for n in ['baseline','published'])
    rows.append([size,*[f"{a[k]} / {b[k]}" for k in ['lua_bytes','native_peak','rss_bytes']]])
lines+=[table(['Size','Lua bytes','Native peak bytes','RSS bytes'],rows),
        'The full CSV and environment record for each rejected run and the fresh baseline are under `benchmarks/results/random100`. The final run is under `benchmarks/results/latest`. Throughput and percentiles describe this host and fixture. The run does not isolate operating system cache effects or establish a universal speedup.',
        '== Experiments',
        'The wrapper trial bypassed the intermediate compact revision record. The native trial batched exact reads across the Lua binding. Neither improved the large random-100 median meaningfully. The unrestricted branch trial favored cached branches during all page loads. The point trial limited that preference to exact lookups. Both branch trials improved the 100k batch and slowed the 10k batch.',
        'Sampling the baseline showed page loading, LZ4 decompression and authenticated decryption in the lookup path. Focused alternating runs on a preseeded 100k store also tested sorting IDs in Lua and in the native binding. Sorting in Lua took 14.48 ms versus 13.68 ms for 40 groups. The native sorted variant took 12.79 ms versus 13.62 ms for its original control. These warm repeated groups are exploratory and do not replace the full trials.',
        'Run `python3 benchmarks/random100.py` to regenerate this report. Compile with `typst compile --root . benchmarks/random100.typ build/reports/random100.pdf`. See `benchmarks/specification.typ` for the workload.']
Path('benchmarks/random100.typ').write_text('\n\n'.join(lines)+'\n')
