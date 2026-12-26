"""Fail closed on incomplete or tampered evidence, even after a new checksum."""
import json, tempfile
from pathlib import Path
from report import validate, PUBLISHED
from run import check, digest
meta,stats=validate(PUBLISHED)
check(len(stats['large'])==7 and len(stats['base']['aes'])==30,'coverage')
with tempfile.TemporaryDirectory() as work:
    folder=Path(work)
    path=folder/'trials.csv'
    lines=(PUBLISHED/path.name).read_text().splitlines()
    (folder/'environment.json').write_text(json.dumps(meta))
    def reject(data,refresh=True):
        path.write_text('\n'.join(data)+'\n')
        altered=dict(meta)
        if refresh: altered['sha256']=digest(path)
        (folder/'environment.json').write_text(json.dumps(altered))
        try:validate(folder)
        except ValueError:return
        raise AssertionError('invalid benchmark accepted')
    (folder/'trials.partial').touch()
    try:validate(folder)
    except ValueError as err:check('unfinished' in str(err),'wrong failure cause')
    else:raise AssertionError('stale results accepted')
    (folder/'trials.partial').unlink()
    reject(lines[:-1])
    reject(lines+[lines[1]])
    reject(lines[:1]+[lines[2],lines[1]]+lines[3:])
    reject(lines[:-1],False)
    for i in (5,7,9,11,15):
        row=lines[1].split(',')
        row[i]='0'
        reject([lines[0],','.join(row),*lines[2:]])
print('PASS coverage, missing rows, duplicates, order, checksum, sample count, latency and memory')
