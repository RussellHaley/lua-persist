"""Check experiment inventory, historical data integrity and the prior v1 study."""
import hashlib, csv, json
from pathlib import Path
from run import check
base=Path('benchmarks/results')
index=json.loads((base/'archive.json').read_text())
for filename, expected in index.items():
    source=base/filename
    check(source.is_file() and hashlib.sha256(source.read_bytes()).hexdigest()==expected,filename)
with open('benchmarks/experiments.csv') as stream:
    entries=list(csv.DictReader(stream))
for entry in entries:
    check(all(entry.values()) and None not in entry,entry)
    doc=entry['evidence']
    check(Path('docs',doc+'.typ').exists() or Path('benchmarks',doc+'.typ').exists(),entry)
    driver=entry['driver']
    if '/' in driver:
        check(Path(driver).exists(),driver)
    else:
        check(any(driver in line.partition(':')[0].split() for line in Path('Makefile').read_text().splitlines() if ':' in line and not line.startswith((' ', '\t', '.'))),driver)
for size in ('base','large'):
    with (base/'matched32-v1'/('bulk-'+size+'.csv')).open() as f:
        raw=list(csv.DictReader(f))
    check(len(raw)==7*7*11,size)
    check(len(set((r['engine'],r['trial'],r['operation']) for r in raw))==len(raw),size)
print('PASS archive',len(index),'files and',len(entries),'registered studies')
