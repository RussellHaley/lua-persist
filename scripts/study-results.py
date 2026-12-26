from pathlib import Path
from statistics import median
import csv
base=Path('build/study')
def rows(name):
    with (base/(name+'.csv')).open() as f: return list(csv.DictReader(f))
def emit(name,head,body):
    def row(items):
        return ','.join('['+str(i)+']' for i in items)+',\n'
    text='#table(columns:(1fr,'+'auto,'*(len(head)-1)+'),inset:4pt,\n'+row(head)
    Path('docs/storage-'+name+'.typ').write_text(text+''.join(map(row,body))+')\n')
for name in ('a','b','binary'):
    data=rows(name)
    tables=[[],[]]
    for provider,codec,mode in dict.fromkeys((r['provider'],r['codec'],r['mode']) for r in data):
        group=[r for r in data if (r['provider'],r['codec'],r['mode'])==(provider,codec,mode)]
        def m(field,op='messages',div=1,digits=0):
            samples=[int(r[field]) for r in group if r['op']==op]
            assert len(samples)==3
            return f'{median(samples)/div:.{digits}f}'
        label=(provider+' '+codec if name=='a' else mode)
        tables[0].append([label,m('file_bytes',div=1024,digits=1),m('bytes',div=1048576,digits=2),
            m('lua',div=1024,digits=1),m('rss',div=1048576,digits=2),m('workspace'),m('peak_pages')])
        tables[1].append([label,m('p50_ns',div=1000),m('p95_ns',div=1000),
            m('p50_ns','update',1000),m('p50_ns','reopen',1000000,2),
            m('p50_ns','get',1000,1),m('p50_ns','latest20',1000,1)])
    emit(name,['Case','File KiB','Write MiB','Lua KiB','RSS MiB','Extra B','Dirty'],tables[0])
    emit(name+'-time',['Case','Batch','p95','Update','Open ms','Get','Last 20'],tables[1])
screen=rows('screen')
def screening():
    for name in dict.fromkeys(r['codec'] for r in screen):
        g=[r for r in screen if r['codec']==name]
        def metric(key,d): return f'{median(int(r[key]) for r in g)/d:.2f}'
        yield [name,metric('encoded',1024),metric('rounded',1024),metric('compress_ns',1e6),metric('decompress_ns',1e6),g[0]['static_bytes']]
emit('screen',['Codec','KiB','Rounded KiB','Encode ms','Decode ms','State B'],screening())
emit('arm',['Object','Text B','Frame B'],[[r['object'].replace('stm32u5xx_hal_','HAL ').replace('_',' '),r['text'],r['max_frame']] for r in rows('arm')])
