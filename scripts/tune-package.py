"""Pin the runtime source set and verify both SDK snapshots after extraction."""
from pathlib import Path
import hashlib,os,shutil,zipfile,tempfile
import scale
out=Path('build/tune').resolve()
out.mkdir(exist_ok=True)
phone=scale.host.phone
original=(phone/'services/platform/tested-inputs.sha256').read_bytes()
pinned=dict(line.split('  ',1)[::-1] for line in original.decode().splitlines())
def sha(data):return hashlib.sha256(data).hexdigest()
def manifest(data):return ''.join(f'{sha(v)}  {k}\n' for k,v in data.items()).encode()
def package(name,previous):
    files={}
    for k,expected in pinned.items():
        candidates=[Path(k)]
        if previous and not k.startswith('build/'):
            candidates=[Path('build/access/base')/k,phone/'build/ui/services/platform/source'/k]
            if (out/'rollback.zip').exists():
                with zipfile.ZipFile(out/'rollback.zip') as z:
                    files[k]=z.read(k)
                assert sha(files[k])==expected
                continue
        files[k]=next(p.read_bytes() for p in candidates if p.is_file() and
                      (not previous or sha(p.read_bytes())==expected))
        if k.startswith('build/'):assert sha(files[k])==expected
    if not previous:
        for mod in ('access','packed','interchange','generation','upgrade'):
            k='persist/'+mod+'.lua'
            files[k]=Path(k).read_bytes()
    inputs=manifest(files)
    if previous:assert inputs==original
    files['inputs.sha256']=inputs
    extras=['LICENSE','build/lmdb/libraries/liblmdb/LICENSE','build/lmdb/libraries/liblmdb/COPYRIGHT']
    if not previous:
        extras+=['build/study/deps/lz4/lib/'+k for k in ['lz4.h','lz4.c','LICENSE']]
    for k in extras:files[k]=Path(k).read_bytes()
    files['SHA256SUMS']=manifest(files)
    archive=out/(name+'.zip')
    with zipfile.ZipFile(archive,'w') as z:
        for k,v in files.items():
            entry=zipfile.ZipInfo(k)
            entry.external_attr=0o100644<<16
            z.writestr(entry,v,compress_type=zipfile.ZIP_DEFLATED)
    print(name,'manifest',sha(inputs),'archive',sha(archive.read_bytes()),flush=True)
    (out/(name+'.sha256')).write_bytes(inputs)
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        root=Path(tmp)
        with zipfile.ZipFile(archive) as z:z.extractall(root)
        for label in ('SHA256SUMS','inputs.sha256'):
            for line in (root/label).read_text().splitlines():
                digest,k=line.split('  ',1)
                assert sha((root/k).read_bytes())==digest
        if previous:return
        scale.host.lz=root/'build/study/deps/lz4/lib'
        scale.out=root
        shutil.copy('build/scale/runner',root/'runner')
        scale.build('fixture',root)
        for folder in ['persist','native']:shutil.copytree(root/folder,root/'fixture'/folder)
        print(scale.run('fixture','spec/tune/contracts.lua',root/'db'))
        # Compile the same translation units against the handset headers without crash hooks.
        for unit in ['tree','lp_native']:
            scale.host.cmd('cc','-O2','-Wall','-Wextra','-Werror','-DLP_FRAMES','-DLP_HOST_TRANSFORMS',
                '-DLZ4_MEMORY_USAGE=12','-I'+str(phone/'third_party/lua'),'-I'+str(phone/'third_party/sqlite'),
                '-I'+str(scale.host.lz),'-I'+scale.host.ssl+'/include','-I'+scale.host.zstd+'/include',
                '-c',root/('native/'+unit+'.c'),'-o',root/(unit+'.o'))
        print('PASS extracted candidate and handset headers')
package('rollback',True)
package('candidate',False)
