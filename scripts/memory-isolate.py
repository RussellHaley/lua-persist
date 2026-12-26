"""One-factor controls use the initial implementation of all other areas."""
from pathlib import Path
import sys,shutil,subprocess
base=Path('build/memory')
def source(i,name):
    return (base/str(i)/'persist'/(name+'.lua')).read_text()
def section(i,name,start,end):
    s=source(i,name)
    return s[s.index(start):s.index(end,s.index(start))]
for i in [2,3,4,5,6]:
    target=base/('solo'+str(i))/'persist'
    shutil.copytree(base/'0'/'persist',target,dirs_exist_ok=True)
    def write(name,text):
        (target/(name+'.lua')).write_text(text)
    if i==2:
        for name in ['init','packed']: write(name,source(2,name))
    if i==3:
        def read_fn(j):return section(j,'init','function DB:_read','function DB:collection')
        write('init',source(0,'init').replace(read_fn(0),read_fn(3)))
        write('query',source(3,'query'))
    if i==4:
        write('query',source(4,'query').replace('return emitted\n    end,true)','return emitted\n    end)'))
    if i==5:
        write('observe',source(5,'observe'))
        # Only the schema type marker is needed from the compact comparison pass.
        write('packed',source(5,'packed'))
        def visit(j):return section(j,'query','function Q:_visit','function Q:each')
        q=source(0,'query').replace(visit(0),visit(5))
        q=q[:q.index('function Q:_snapshot')]+source(5,'query')[source(5,'query').index('function Q:_snapshot'):]
        write('query',q.replace('filters or empty','filters or {}').replace('end,not rawSnapshot)','end)'))
    if '--prepare' not in sys.argv:
        subprocess.run([sys.executable,'scripts/memory.py','solo'+str(i)],check=True,timeout=180)
