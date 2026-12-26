import subprocess,sys,os,tempfile
from pathlib import Path
out=Path('build/rc3')
for h in sys.argv[1:] or ['map','failure','policy','cursor','stats','focus','generation','work']:
    cases={'map':[['1048576'],['16777216']],'work':[[str(n),k] for n in (10000,100000) for k in ('narrow','cover')]}.get(h,[[]])
    with (out/(h+'.tsv')).open('w') as f:
        for args in cases:
            for rep in range(1,4):
                with tempfile.TemporaryDirectory(dir=out) as td:
                    r=subprocess.run(['build/cost/runner',f'spec/rc3/{h}.lua',td+'/db',*args],text=True,stdout=subprocess.PIPE,timeout=500,check=True)
                    assert 'PASS' in r.stdout and 'MEM,' in r.stdout,r.stdout
                    for line in r.stdout.splitlines():
                        print(h,rep,*args,*line.replace(',',' ').split(),sep='\t',file=f,flush=True)
                    print(h,rep,*args,r.stdout.splitlines()[-1],flush=True)
