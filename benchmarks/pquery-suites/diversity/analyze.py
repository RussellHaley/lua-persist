"""Supplemental prepared SQLite read comparison after collecting planner statistics."""
from run import args, compile_tools, provenance, invoke
from fixture import verify, save, sha
from pathlib import Path
import csv,json,sqlite3,shutil,tempfile

def run(a,tools):
    md=provenance()
    md.update(analysis_library=sqlite3.sqlite_version,trials=a.trials,sizes=a.sizes,
              datasets=a.datasets,only=a.only,driver=sha(Path(__file__)),fixtures={})
    compile_tools(tools)
    md['binary']=sha(tools/'sql')
    with (a.out/'samples.csv').open('w') as f,(a.out/'plans.jsonl').open('w') as plans:
        writer=csv.writer(f)
        writer.writerow(['dataset','size','case','trial','phase','ns','rss_B','sqlite_B'])
        for n in a.sizes:
            for dataset in a.datasets:
                folder=a.fixtures/dataset/str(n)
                m=verify(folder)
                md['fixtures'][dataset+'/'+str(n)]=sha(folder/'manifest.json')
                with tempfile.TemporaryDirectory() as tmp:
                    root=Path(tmp)
                    db=root/'snapshot.sqlite'
                    shutil.copyfile(folder/'snapshot.sqlite',db)
                    connection=sqlite3.connect(db)
                    connection.execute('ANALYZE')
                    save(a.out/f'{dataset}-{n}-stats.json',connection.execute('SELECT * FROM sqlite_stat1').fetchall())
                    connection.commit()
                    connection.close()
                    for op,case in json.loads((folder/'cases.json').read_text()).items():
                        if len(case)>2 or (a.only and op not in a.only):continue
                        data,plan,_=invoke(root,m,op,case,'sqlite',a.trials,tools)
                        print(json.dumps(dict(dataset=dataset,size=n,case=op,**plan)),file=plans)
                        for i,r in enumerate(data):
                            writer.writerow([dataset,n,op,i,r['phase'],r['ns'],r['rss_B'],r['sqlite_B']])
                assert verify(folder)==m
                print(dataset,n,'verified',flush=True)
    save(a.out/'environment.json',md)
if __name__=='__main__':
    with tempfile.TemporaryDirectory() as td: run(args(),Path(td))
