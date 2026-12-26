import scale,sys,tempfile,shutil
from pathlib import Path
out=Path('build/access').resolve()
out.mkdir(exist_ok=True)
shutil.copy(scale.out/"runner",out/"runner")
scale.out=out
scale.build('new')
lm=out/'new/lp_lmdb.so'
if not lm.exists():lm.symlink_to(Path('build/lp_lmdb.so').resolve())
with tempfile.TemporaryDirectory(dir=out) as tmp:
    print(scale.run('new','spec/access/check.lua',tmp+'/db'))
if 'bench' in sys.argv:
    import csv
    from statistics import median
    src=Path('spec/cache-study.lua').read_text().replace('encryption={keyFile=key}','encryption={keyRef=require("lab").issue(1)}')
    src=src.replace('local d=persist.open(path,opts)','''
local g={authority=function() return "profile" end,authorize=function() return true end}
if key=="bound" then g.valid=function(_,t) return t==1 end end
if key=="bound" or key=="decorated" then opts.policy=g end
if key=="rows" then
    local raw=opts
    opts={layout="binary",provider={open=function()
        local e=require("persist.providers.native").open(path,raw)
        e.authority,e.authorize,e.rowPolicy=g.authority,g.authorize,true
        return e
    end}}
end
local owner=persist.open(path,opts)
local function work(d)
''').replace('d.env:metrics()','(opts.policy and d:cacheStats() or d.env:metrics())').replace('if d.cacheLimit and d.env.cacheLimit then','if false then')
    src=src.replace('c:update(id,{body="edited"..id})','''if opts.policy then
            local ok,e=owner:request(1,function(db) db:collection("messages"):update(id,{body="edited"..id}) end)
            assert(ok,not ok and e.phase or "")
        else c:update(id,{body="edited"..id}) end''')
    src=src.replace('phase("update",100,function(i) return i end)', '''if opts.policy then return end
phase("update",100,function(i) return i end)''')
    src=src.split('d:close()\nd=persist.open')[0]+'''
end
if opts.policy then local ok,e=owner:request(1,work) assert(ok,not ok and e.phase or "")
    local function stats()
        local pass,s=owner:request(1,function(d) return d:cacheStats() end)
        assert(pass)
        return s
    end
    local before=stats()
    for id=1,100 do
        local t=clock_ns()
        assert(owner:request(1,function(db) db:collection("messages"):update(id,{body="edited"..id}) end))
        record_time(id,clock_ns()-t)
    end
    finish_time("update",100)
    local after=stats()
    print(("CACHE,%d,%d,%d,%d,%d"):format(after.reads-before.reads,after.hits-before.hits,after.cachePages,after.cacheBytes,after.nativePeak))
    usage(0,after.peakPages)
    assert(owner:request(1,function(db) for i=1,100 do assert(db:collection("messages"):get(i).body=="edited"..i) end end))
else work(owner) end
owner:close()
print("PASS")
'''
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        tmp=Path(tmp)
        script=tmp/'access.lua'
        script.write_text(src)
        scale.run('new',script,tmp/'seed','plain','seed','256')
        modes=['plain','rows','decorated','bound']
        rows=[]
        for i in range(12):
            for mode in modes[i%4:]+modes[:i%4]:
                shutil.copyfile(tmp/'seed',tmp/'work')
                lines=scale.run('new',script,tmp/'work',mode,'measure','256').splitlines()
                assert lines.pop()=='PASS' and len(lines)==15
                for k in range(0,15,3):
                    rows.append([i,mode]+sum([x.split(',')[1:] for x in lines[k:k+3]],[]))
        with (out/'access.csv').open('w') as f:
            w=csv.writer(f)
            w.writerow('trial mode phase n total_ns p50_ns p95_ns max_ns reads hits pages cache_bytes native_peak rss lua_peak sqlite dirty'.split())
            w.writerows(rows)
        for mode in modes:
            a=[r for r in rows if r[1]==mode]
            print(mode,*(round(x,2) for x in [median(sum(int(r[4]) for r in a if r[0]==i) for i in range(12))/1e6,
                *[median(int(r[5]) for r in a if r[2]==op)/1000 for op in ('repeat','uniform','update')],
                *[median(int(r[j]) for r in a if r[2]=='update')/unit for j,unit in ((12,1024),(14,1024),(13,2**20))]]))
