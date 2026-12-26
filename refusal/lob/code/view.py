# Просмотр настроечных результатов: python3 -I view.py папка
import csv,glob,sys,collections as C,numpy as np
D=C.defaultdict(lambda:np.zeros(7))
for f in glob.glob(sys.argv[1]+'/*.csv'):
    for r in csv.DictReader(open(f)): D[(r['inst'],r['H'],r['rule'],r['N'],r['model'],r['day'])]+=np.array([float(r[k]) for k in('windows','profit','posted','filled','promise','option','replay')])
ks=sorted({k[:4] for k in D},key=lambda k:(k[0],int(k[1]),k[2],int(k[3])))
for k in ks:
    days=sorted({q[5] for q in D if q[:4]==k}); o=[]
    for m in('отказ','строка','слой','изломы','всегда'):
        x=np.array([D[(*k,m,d)][1]/max(D[(*k,m,d)][0],1) for d in days]); z=sum(D[(*k,m,d)] for d in days); n=sum(D[(*k,'всегда',d)][0] for d in days)
        w=np.array([D[(*k,'всегда',d)][0] for d in days]); x=np.array([D[(*k,m,d)][1] for d in days])/w
        o.append(f"{m} {x.mean():7.3f}±{x.std(ddof=1)/len(x)**.5:5.3f} (об {z[4]/n:6.2f}, исп {z[3]/n:4.2f})")
    print(*k,len(days),' | '.join(o))
