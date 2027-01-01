import math, json, statistics as st, sys
from pathlib import Path
d=[json.loads(s) for s in Path(sys.argv[1]).read_text().splitlines()]
def summarize(series):
 a=sorted(series)
 return dict(n=len(a),p50=round(st.median(a),3),p95=round(a[math.ceil(len(a)*.95)-1],3),max=round(max(a),3))
r={}
for label,group in [('initial',[x for x in d if x['i']==0]),('repeat',[x for x in d if x['i']>0]),('all',d)]:
 r[label]={}
 for k in ['lexicon_ms','first_frame_ms','frame_mib','type_mib','closed_mib','key_ms','full_draw_ms','partial_draw_ms']:
  if not all(k in x for x in group): continue
  r[label][k]=summarize([v for x in group for v in (x[k] if type(x[k])==list else [x[k]])])
 print(label,'  '.join(k+'='+str(v['p50'])+'/'+str(v['p95']) for k,v in r[label].items()))
Path(sys.argv[1]).with_suffix('.summary.json').write_text(json.dumps(r,indent=2))
