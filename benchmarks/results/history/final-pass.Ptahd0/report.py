import csv
from pathlib import Path
d=Path(__file__).parent
names={'aes':'LPS3 + LZ4 + AES','compact':'Native plain','lz4':'Native LZ4','lmdb':'LP on LMDB','sqlite':'LP on SQLite','lua':'Lua SQLite','c':'C SQLite'}
for scale in ['base','large']:
    rows=list(csv.reader((d/('bulk-'+scale+'.summary.csv')).open()))[1:]
    assert len(rows)==7
    with Path('docs/final-'+scale+'.typ').open('w') as f:
        for fields,headers in [([1,5,9,6,7,8],['Total','Get','Edit','Phone','Last 20','Peers']),([12,13,14,15,16],['RSS MiB','Lua KiB','SQL KiB','Tree KiB','File KiB'])]:
            print('#table(columns:(1.65fr,'+'1fr,'*len(fields)+'),align:(left,'+'right,'*len(fields)+'),',file=f)
            print('[*Path*],'+','.join('[*'+v+'*]' for v in headers)+',',file=f)
            for row in rows:
                print('['+names[row[0]]+'],'+','.join('['+(row[i] if float(row[i]) else '–')+']' for i in fields)+',',file=f)
            print(')',file=f)
