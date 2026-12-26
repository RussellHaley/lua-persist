from pathlib import Path
import csv,subprocess,tempfile,sys
cost=sys.argv[1:]==['cost']
base=Path('build/cost' if cost else 'build/sdk')
base.mkdir(parents=True,exist_ok=True)
with (base/'large.partial').open('w') as f:
    w=csv.writer(f,lineterminator='\n')
    w.writerow('provider records matches pages max_visits visits fetches decoded first_us median_us p95_us worst_us load_us reopen_us writes page_reads file lua_peak rss'.split())
    for engine in ['lmdb','tree','sqlite','mapped']:
        with tempfile.TemporaryDirectory(dir=base) as td:
            db=Path(td)/'db'
            lines=subprocess.check_output(['build/five/runner','spec/sdk/large.lua',engine,db,'100000','cost' if cost else 'reference'],text=True,timeout=480).splitlines()
            print(*lines,flush=True)
            assert lines[-1].startswith('PASS') and len(lines[-1].split())==17
            mem=lines[0].split(',')
            w.writerow([*lines[-1].split()[1:],db.stat().st_size,mem[2],mem[1]])
            f.flush()
(base/'large.partial').replace(base/'large.csv')
