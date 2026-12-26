import csv,glob,collections,numpy as np
from math import erfc,sqrt
D=collections.defaultdict(dict)
for f in glob.glob('results/robust_4001_*.csv'):
    for r in csv.DictReader(open(f)):
        for w in ('promise','rule','solver','median'): D[r['method'],w][int(r['seed'])]=float(r[w])
M=['изломы','один слой','старая ЛП','правка катов H=1','правка катов H=2']; n=len(D[M[0],'rule']); arr=lambda m,w: np.array([D[m,w][s] for s in sorted(D[m,w])]); print('задач',n); print('способ               обещание  наим. объём  решатель  медиана вершин')
for m in M: print(f'{m:20s}'+''.join(f'{arr(m,w).mean():10.2f}' for w in ('promise','rule','solver','median')))
def cmp(a,b,w): d=arr(a,w)-arr(b,w); se=d.std(ddof=1)/n**.5; return d.mean(),1.975*se,erfc(abs(d.mean())/se/sqrt(2))
H=[('один слой','rule'),('один слой','median'),('правка катов H=1','rule'),('правка катов H=1','median')]; R=[cmp('изломы',b,w) for b,w in H]; o=np.argsort([r[2] for r in R]); run=0; adj={}
for j,i in enumerate(o): run=max(run,min(1,(4-j)*R[i][2])); adj[i]=run
for i,(b,w) in enumerate(H): m,h,p=R[i]; print(f'изломы − {b}, {w}: {m:+.2f} [{m-h:.2f}; {m+h:.2f}], p Холм {adj[i]:.2g}')
print('описательно'); 
for b in M[1:]:
    for w in ('rule','solver','median'): m,h,p=cmp('изломы',b,w); print(f'  изломы − {b}, {w}: {m:+.2f} [{m-h:.2f}; {m+h:.2f}]')
