import csv,glob,collections,numpy as np
from math import erfc,sqrt
A=collections.defaultdict(dict); P=collections.defaultdict(dict); O=collections.defaultdict(list)
for f in glob.glob('results/hydro_1_*.csv'):
    for r in csv.DictReader(open(f)): k=(float(r['c']),r['method']); s=int(r['seed']); A[k][s]=float(r['actual']); P[k][s]=float(r['promise']); O[k].append(float(r['offer']))
M=['отказ','оболочка','слой','изломы']; S=sorted(A[0.0,'точное']); n=len(S); arr=lambda X,k: np.array([X[k][s] for s in S]); print('наборов',n); T975=2.093   # Стьюдент, 19 степеней свободы
print('c    способ      потеря против точного   обещано сверх оптимума   предложено резерва (из 10)   обещание ниже оптимума')
for c in (0.0,0.5,1.0):
    print(f'{c:3.1f}  точное                                                            {np.mean(O[c,"точное"]):5.2f}')
    for m in M:
        d=arr(A,(c,'точное'))-arr(A,(c,m)); e=arr(P,(c,m))-arr(P,(c,'точное')); print(f'     {m:10s} {d.mean():8.2f} (макс {d.max():7.1f})   {e.mean():10.2f}              {np.mean(O[c,m]):5.2f}                {(e<-1e-3*1).sum()} из {n}')
R=[]
for c in (0.0,0.5,1.0): d=arr(A,(c,'изломы'))-arr(A,(c,'отказ')); se=d.std(ddof=1)/n**.5; R.append((c,d.mean(),T975*se,erfc(abs(d.mean())/se/sqrt(2)),(d>1e-6).sum(),(d<-1e-6).sum()))
o=np.argsort([r[3] for r in R]); run=0; adj={}
for j,i in enumerate(o): run=max(run,min(1,(3-j)*R[i][3])); adj[i]=run
for i,(c,m,w,p,u,l) in enumerate(R): print(f'c={c}: изломы − отказ: {m:+.2f} [{m-w:.2f}; {m+w:.2f}], p Холм {adj[i]:.2g}, лучше {u}, хуже {l} из {n}')
for c in (0.0,0.5,1.0):
    for b in ('слой','оболочка'): d=arr(A,(c,'изломы'))-arr(A,(c,b)); w=T975*d.std(ddof=1)/n**.5; print(f'описательно c={c}: изломы − {b}: {d.mean():+.2f} [{d.mean()-w:.2f}; {d.mean()+w:.2f}]')
