import csv,os,tempfile,subprocess
from pathlib import Path
with open('build/seven/traffic.csv','w') as f:
    w=csv.writer(f,lineterminator='\n')
    w.writerow(['engine','category','frames','raw','compressed','issued'])
    for engine in ['lz4','aes']:
        with tempfile.TemporaryDirectory() as td:
            key=Path(td)/'key'
            key.write_bytes(os.urandom(32))
            key.chmod(0o600)
            r=subprocess.run(['build/five/runner','spec/seven/workload.lua',engine,str(key.parent/'db'),
                'base',str(key),'build/seven/bodies','trace'],capture_output=True,text=True,check=True,timeout=60)
            assert r.stdout.splitlines()[-1]=='PASS'
            frames=list(csv.reader(r.stderr.splitlines()))
            assert sum(int(x[4]) for x in frames)==int(next(x for x in r.stdout.splitlines() if x.startswith('TREE')).split()[2])
            for category in ['root','branch','leaf']:
                hits=[x for x in frames if x[1]==category]
                w.writerow([engine,category,len(hits),*[sum(int(x[i]) for x in hits) for i in (2,3,4)]])
