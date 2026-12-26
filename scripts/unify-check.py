from pathlib import Path
import scale,tempfile,os,shutil
scale.out=Path('build/unify').resolve()
with tempfile.TemporaryDirectory(dir=scale.out) as temp:
    path=Path(temp)/'db'
    def test(stage,mode,code=0):
        value=scale.run(stage,'spec/unify/check.lua',path,mode,'10000',code=code)
        assert code or value.endswith('PASS')
        print(stage,mode,value,flush=True)
    test('base','oldwide')
    test('final','readwide')
    path.unlink()
    test('base','seed')
    old=path.read_bytes()
    for i in range(7):
        test('final','resume' if i==0 else 'migrate')
        assert old==path.read_bytes()
        Path(str(path)+'.new').unlink()
    path.unlink()
    for stage in ['base','final']:
        test(stage,'fragment')
        src=path.read_bytes()
        for i in range(6):
            path.write_bytes(src)
            test(stage,'compact')
            test(stage,'verify')
        if stage=='final':
            for point,code in [('LP_STOP_PAGES',81),('LP_STOP_ROOT',82)]:
                path.write_bytes(src)
                os.environ[point]='1'
                test(stage,'compact',code)
                del os.environ[point]
                test(stage,'verify')
        path.unlink()
