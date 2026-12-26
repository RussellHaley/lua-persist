from pathlib import Path
from statistics import median
import csv
with open('build/lookup/results.csv') as f:
    data=list(csv.DictReader(f))
assert len(data)==64*9
cases=[(mode,str(aes)) for aes in (0,1) for mode in ('baseline','fused','partial','full')]
def label(case):
    return ('AES ' if case[1]=='1' else '')+case[0]
def metric(case,op,k='p50_ns',div=1000,digits=2):
    values=[r[k] for r in data if (r['mode'],r['aes'])==case and r['op']==op]
    assert len(values)==8
    if not any(values): return '—'
    return f'{median(map(int,values))/div:.{digits}f}'
def table(name,cols,fn):
    lines=['#table(columns:(1fr,'+'auto,'*len(cols)+'),inset:4pt,']
    for row in [['Plan',*cols]]+[[label(c),*fn(c)] for c in cases]:
        lines.append(','.join('['+str(x)+']' for x in row)+',')
    Path('docs/lookup-'+name+'.typ').write_text('\n'.join(lines+[')','']))
reads=['row','name','hotrow','hotname','miss']
writes=['insert25','update_name','update_notes','update_phone']
for key in ['p50_ns','p95_ns']:
    table(key[:3],['Row','Name','Hot row','Hot name','Miss'],lambda c:[metric(c,op,key) for op in reads])
table('writes',['Insert 25','Rename','Note edit','Phone edit'],lambda c:[metric(c,op) for op in writes])
table('traffic',['Seed','Renames','Notes','Phones'],lambda c:[metric(c,op,'written',1024,1) for op in writes])
table('memory',['File','RSS','Lua','Dirty','Row reads','Name reads'],lambda c:[
    *[metric(c,'row',k,1024,1) for k in ['file_bytes','rss','lua']],metric(c,'row','dirty',1,0),
    metric(c,'row','reads',1,0),metric(c,'name','reads',1,0)])
