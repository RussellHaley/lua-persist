"""Fail closed on incomplete or tampered evidence, even after a new checksum."""
import json, tempfile
from pathlib import Path
from report import validate, PUBLISHED
from run import check, digest, schedule
meta,stats=validate(PUBLISHED)
engines,sizes,reps=schedule(meta['contract'],meta['mode'])
check(len(stats['large'])==len(engines) and len(stats['base']['aes'])==30,'coverage')
if meta['contract']==3:
    check('mbedtls' in stats['base'] and reps==8,'Mbed TLS coverage')
    from report import render
    typ,md=render(meta,stats)
    check('Mbed TLS' in md and 'OpenSSL' in md and 'Mbed TLS' in typ and 'OpenSSL' in typ,
          'crypto providers missing from report')
archive=Path('benchmarks/results/matched-v2')
if archive.exists():
    historical,old_stats=validate(archive)
    check(historical['contract']==2 and len(old_stats['large'])==7,'historical coverage')
v3_archive=Path('benchmarks/results/matched-v3-ae23c1c')
historical,old_stats=validate(v3_archive)
check(historical['contract']==3 and historical['revision']=='ae23c1c1de97d3d9fbff9d841c87b6ddb647d0b4'
      and not historical['dirty'] and historical['mode']=='full','historical v3 coverage')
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
    if meta['contract']==3:
        path.write_bytes((PUBLISHED/path.name).read_bytes())
        altered=dict(meta,dependencies={})
        (folder/'environment.json').write_text(json.dumps(altered))
        try:validate(folder)
        except ValueError as err:check('provenance' in str(err),'wrong provenance failure')
        else:raise AssertionError('missing dependency provenance accepted')
print('PASS coverage, missing rows, duplicates, order, checksum, sample count, latency and memory')
