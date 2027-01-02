"""Create sealed Suite 4 inputs. Source TSV and both ready-to-copy stores are retained."""
import argparse, hashlib, importlib, json, os, re, sqlite3, subprocess, tempfile
from pathlib import Path
HERE=Path(__file__).resolve().parent
SDK=HERE.parents[2]
HOST=SDK/'build/host'
PROFILES=['retail','music','telemetry','organizer','inventory']
SIZES=[1000,10000,100000]
NATIVE={'mbedtls':HOST/'pool-mbedtls','openssl':HOST/'pool'}
def env(engine,root=SDK):
    return dict({k:v for k,v in os.environ.items() if not k.startswith(('LUA_','PQ_LUA_'))},
        LUA_CPATH=str(NATIVE[engine]/'?.so'),LUA_PATH=str(root/'?.lua')+';'+str(root/'?/init.lua'))
def sha(p):
    with p.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def save(p,d):
    p.write_text(json.dumps(d,indent=2)+'\n')
def verify(folder):
    manifest=json.loads((folder/'manifest.json').read_text())
    for f,h in manifest['files'].items():
        if sha(folder/f)!=h:raise ValueError('fixture changed '+str(folder/f))
    return manifest
def ident(x):
    assert re.fullmatch('[a-zA-Z][a-zA-Z_0-9]*',x),x
    return x
def create(folder,profile,n):
    folder.mkdir(parents=True,exist_ok=False)
    tables,cases=importlib.import_module(profile).build(n)
    assert len(cases)>=5 and max(len(rows) for fields,indexes,rows in tables.values())>=n
    sql=sqlite3.connect(folder/'snapshot.sqlite')
    sql.execute('PRAGMA page_size=4096')
    descriptor=[]
    for slot,(table,(fields,indexes,rows)) in enumerate(tables.items(),1):
        ident(table)
        cols=['id INTEGER PRIMARY KEY']+[ident(f)+(' TEXT' if t=='bytes' else ' INTEGER')+' NOT NULL' for f,t in fields.items()]
        sql.execute('CREATE TABLE '+table+'('+','.join(cols)+')')
        ix=[]
        for spec in indexes:
            name,*keys=spec if isinstance(spec,tuple) else (spec,spec)
            assert all(k in fields for k in keys),spec
            sql.execute('CREATE INDEX '+table+'_'+ident(name)+' ON '+table+'('+','.join(keys)+')')
            ix.append(','.join(spec) if isinstance(spec,tuple) else spec)
        descriptor.append('\t'.join([table,str(slot),*(ident(k)+':'+v for k,v in fields.items()),*ix]))
        with (folder/(table+'.tsv')).open('w') as out:
            for r in rows:
                assert len(r)==len(cols)
                values=[str(int(x)) if isinstance(x,bool) else str(x) for x in r]
                assert all(x and not any(y in x for y in '\r\n\t') for x in values)
                print(*values,sep='\t',file=out)
        sql.executemany('INSERT INTO '+table+' VALUES ('+','.join('?' for _ in cols)+')',rows)
    sql.commit()
    assert sql.execute('pragma integrity_check').fetchone()==('ok',)
    sql.close()
    (folder/'schema.tsv').write_text('\n'.join(descriptor)+'\n')
    for op,definition in cases.items():
        ident(op)
        assert len(definition) in (2,3) and isinstance(definition[0],str)
        assert all(isinstance(x,int) for x in definition[1]),op
    save(folder/'cases.json',cases)
    # Public deterministic fixture material. Production keys never enter the suite.
    key=folder/'synthetic.key'
    key.touch(mode=0o600)
    key.write_bytes(hashlib.sha256(b'LP Suite 4 public synthetic test data only').digest())
    subprocess.run([HOST/'runner',HERE/'seed.lua',folder,folder/'snapshot.db',key],
                   cwd=SDK,env=env('mbedtls'),check=True)
    save(folder/'manifest.json',dict(profile=profile,n=n,rows={t:len(v[2]) for t,v in tables.items()},
        generator=sha(HERE/(profile+'.py')),seed=sha(HERE/'seed.lua'),
        files={p.name:sha(p) for p in sorted(folder.iterdir()) if p.is_file()}))
    verify(folder)
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--fixtures',required=True,type=Path)
    ap.add_argument('--datasets',nargs='+',default=PROFILES,choices=PROFILES)
    ap.add_argument('--sizes',type=int,nargs='+',default=SIZES,choices=SIZES)
    a=ap.parse_args()
    for n in a.sizes:
        for dataset in a.datasets:
            p=a.fixtures.resolve()/dataset/str(n)
            if (p/'manifest.json').exists():
                m=verify(p)
                assert m['generator']==sha(HERE/(dataset+'.py')) and m['seed']==sha(HERE/'seed.lua'),p
            else:create(p,dataset,n)
            print('Verified',dataset,n,flush=True)
