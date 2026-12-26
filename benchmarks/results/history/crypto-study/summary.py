from statistics import median
import csv
r=list(csv.DictReader(open('build/crypto-study/crypto.csv')))
for lib,e in dict.fromkeys((x['library'],x['mode']) for x in r):
 g=[x for x in r if (x['library'],x['mode'])==(lib,e)]
 print(lib,e,len(g),median(sum(int(x['total_ns']) for x in g if int(x['trial'])==i) for i in set(int(x['trial']) for x in g))/1e6,[round(median(int(x['p50_ns']) for x in g if x['operation']==o)/1000,2) for o in ('get','phone','latest20','messages','update')],[median(int(x[k]) for x in g) for k in ['rss_bytes','lua_bytes','workspace','tree_written','file_bytes']])
