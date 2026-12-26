import csv,glob,collections,numpy as np
from math import erfc,sqrt
# при 200 наблюдениях распределение Стьюдента почти нормальное: квантиль 1,972, p по нормальному закону
D=collections.defaultdict(dict); Pm=collections.defaultdict(dict); O=collections.defaultdict(list)
for f in glob.glob('results/order_1001_?.csv'):
    for r in csv.DictReader(open(f)):
        k=(r['method'],float(r['param'])); s=int(r['seed']); D[k][s]=float(r['exact']); Pm[k][s]=float(r['promise']); O[k].append(int(r['ordered']))
print('способ            задач  точная  обещание  обещание−точная  по порядку')
for k in D:
    s=sorted(D[k]); e=np.array([D[k][i] for i in s]); p=np.array([Pm[k][i] for i in s]); print(f'{k[0]:12s}{k[1]:5.0f} {len(s):5d} {e.mean():8.2f} {p.mean():8.2f} {(p-e).mean():10.2f} {np.mean(O[k]):12.2f}')
def cmp(a,b):
    s=sorted(set(D[a])&set(D[b])); d=np.array([D[a][i]-D[b][i] for i in s]); se=d.std(ddof=1)/len(d)**.5; h=(1.972 if len(d)>150 else 1.984)*se
    return d.mean(),h,erfc(abs(d.mean())/se/sqrt(2)) if se>0 else 1.0,len(d),(d>1e-6).sum(),(d<-1e-6).sum()
o=('порядок',50.0); H=[('С1',o,('слои',400.0)),('С2',o,('слои',50.0)),('С3',o,('старая',1.0))]
R=[cmp(a,b) for _,a,b in H]; idx=np.argsort([r[2] for r in R]); run=0; adj={}
for j,i in enumerate(idx): run=max(run,min(1,(3-j)*R[i][2])); adj[i]=run
for i,(h,a,b) in enumerate(H): m,w,p,n,u,l=R[i]; print(f'{h}: {a} − {b}: {m:+.2f} [{m-w:.2f}; {m+w:.2f}], p={p:.2g}, Холм {adj[i]:.2g}, лучше {u}, хуже {l} из {n}')
print('описательно:')
for a,b in [(('порядок',100.0),('двоичный',100.0)),(('порядок',100.0),('слои',100.0)),(('порядок',25.0),('порядок',50.0)),(('порядок',100.0),('слои',400.0)),(('порядок',50.0),('оболочка',0.0))]:
    m,w,p,n,u,l=cmp(a,b); print(f'{a} − {b}: {m:+.2f} [{m-w:.2f}; {m+w:.2f}], лучше {u}, хуже {l} из {n}')
