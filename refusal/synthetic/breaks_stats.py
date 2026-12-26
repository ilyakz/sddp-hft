import csv,glob,collections,numpy as np
from math import erfc,sqrt
D=collections.defaultdict(dict); P=collections.defaultdict(dict); V=collections.defaultdict(list)
for f in glob.glob('results/breaks_3001_?.csv'):
    for r in csv.DictReader(open(f)): k=(float(r['gamma']),r['method']); s=int(r['seed']); D[k][s]=float(r['exact']); P[k][s]=float(r['promise']); V[k].append(float(r['volume']))
M=['один слой','слои 50','изломы','оболочка','отказ']; G=sorted({k[0] for k in D}); n=len(D[0.0,M[0]]); print('задач',n,'\nточная прибыль / обещание / объём')
A=lambda g,m,X=D: np.array([X[g,m][s] for s in sorted(X[g,m])])
print('γ     лучшая найденная  '+''.join(f'{m:>26s}' for m in M))
for g in G: print(f'{g:4.1f}  {A(g,"лучшая найденная").mean():10.2f}        '+''.join(f'  {A(g,m).mean():7.2f}/{A(g,m,P).mean():7.2f}/{np.mean(V[g,m]):5.0f}' for m in M))
def cmp(g,a,b): d=A(g,a)-A(g,b); se=d.std(ddof=1)/n**.5; return d.mean(),1.972*se,erfc(abs(d.mean())/se/sqrt(2)),(d>1e-6).sum(),(d<-1e-6).sum()
R=[cmp(g,'изломы','слои 50') for g in G]; o=np.argsort([r[2] for r in R]); run=0; adj={}
for j,i in enumerate(o): run=max(run,min(1,(len(R)-j)*R[i][2])); adj[i]=run
for i,g in enumerate(G): m,w,p,u,l=R[i]; print(f'γ={g}: изломы − слои 50: {m:+.2f} [{m-w:.2f}; {m+w:.2f}], p Холм {adj[i]:.2g}, лучше {u}, хуже {l}')
print('описательно:')
for g in G:
    for b in ('один слой','оболочка','отказ'): m,w,p,u,l=cmp(g,'изломы',b); print(f'  γ={g}: изломы − {b}: {m:+.2f} [{m-w:.2f}; {m+w:.2f}]')
for m in M: print('обещание меньше лучшей найденной прибыли,',m,':',sum(int((A(g,m,P)<A(g,'лучшая найденная')-1e-4).sum()) for g in G),'из',n*len(G))
